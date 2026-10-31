#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// Browse for nearby hosts over MultipeerConnectivity, tap one to join, show progress, retry on failure.
/// Once the host accepts, the transport is handed to a `ClientSession` (via `AppModel.join`) and the lobby opens.
struct JoinView: View {
    let model: AppModel
    @State private var browser: MultipeerTransport?
    @State private var flow = JoinFlow()
    @State private var handedOff = false

    var body: some View {
        Group {
            if let browser {
                JoinBrowserContent(browser: browser, flow: flow,
                                   onJoin: join, onRetry: retry, onCancel: cancel)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AppBackground() }
        .navigationTitle("Join a game")
        .onAppear(perform: startBrowsing)
        .onDisappear(perform: stopBrowsing)
        .onChange(of: browser?.joinState) { _, state in handle(state) }
        .sensoryFeedback(.error, trigger: flow.failureMessage) { _, new in new != nil }
    }

    private func startBrowsing() {
        guard browser == nil else { return }
        let transport = MultipeerTransport(displayName: model.profile.name, role: .client)
        transport.start()
        browser = transport
        flow = JoinFlow()
        handedOff = false
    }

    private func stopBrowsing() {
        guard !handedOff else { return }
        browser?.stop()
        browser = nil
        flow.cancel()
    }

    /// Gives up on the current host. MultipeerConnectivity can't withdraw an invitation, so if one is still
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
        let fresh = MultipeerTransport(displayName: model.profile.name, role: .client)
        fresh.start()
        self.browser = fresh
    }

    private func join(_ host: DiscoveredHost) {
        guard let browser, flow.begin(host) else { return }
        browser.invite(host)
        handle(browser.joinState)   // invite can fail or succeed synchronously with an unchanged state
    }

    private func retry() {
        guard let browser, let host = flow.retry() else { return }
        browser.invite(host)
        handle(browser.joinState)
    }

    private func handle(_ state: MultipeerTransport.JoinState?) {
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
    let browser: MultipeerTransport
    let flow: JoinFlow
    let onJoin: (DiscoveredHost) -> Void
    let onRetry: () -> Void
    let onCancel: () -> Void
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?
    /// Nothing found for a while: likely Local Network access was denied, which MultipeerConnectivity reports
    /// as silence rather than an error.
    @State private var searchIsSlow = false

    /// How long to look before suggesting the Local Network setting.
    static let slowSearchDelay: Duration = .seconds(10)

    var body: some View {
        let hosts = JoinFlow.sorted(browser.discoveredHosts)
        ScrollView {
            VStack(spacing: 16) {
                if isInCall { faceTimeCard }
                if let error = browser.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(AppTheme.Spacing.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassEffect(.regular.tint(Color(paletteIndex: 5).opacity(0.3)), in: .rect(cornerRadius: AppTheme.Radius.card))
                }
                if let message = flow.failureMessage {
                    failureCard(message)
                }
                if hosts.isEmpty {
                    VStack(spacing: 16) {
                        RadarView()
                        Text("Looking for games nearby…")
                            .font(.title3.weight(.bold))
                            .fontDesign(.rounded)
                        Text("Ask a friend to tap Host on their phone. Keep phones close with Wi-Fi or Bluetooth on.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 40)
                    // On a FaceTime call the card above is the help; Local Network settings are beside the point.
                    if searchIsSlow, !isInCall {
                        LocalNetworkHelpCard(title: "Can't see anyone?")
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                } else {
                    ForEach(hosts) { host in
                        HostRow(host: host, isConnecting: flow.isConnecting && flow.host == host,
                                isDisabled: flow.isConnecting && flow.host != host) { onJoin(host) }
                    }
                }
            }
            .padding(16)
            .animation(.snappy, value: hosts)
            .animation(.snappy, value: searchIsSlow)
            .animation(.snappy, value: isInCall)
        }
        .safeAreaBar(edge: .bottom) { joiningBar }
        .task(id: hosts.isEmpty) {
            searchIsSlow = false
            guard hosts.isEmpty else { return }
            try? await Task.sleep(for: Self.slowSearchDelay)
            if !Task.isCancelled { searchIsSlow = true }
        }
    }

    private var isInCall: Bool { sharePlay?.isInCall == true }

    /// On a FaceTime call, joining happens from the call itself, not from this screen.
    private var faceTimeCard: some View {
        Label {
            Text("On a FaceTime call? You don't need this screen. Ask the host to tap Play on FaceTime, then tap Join at the top of your call.")
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "shareplay")
        }
        .font(.subheadline.weight(.semibold))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(Color(paletteIndex: 2).opacity(0.18)), in: .rect(cornerRadius: AppTheme.Radius.card))
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    @ViewBuilder
    private var joiningBar: some View {
        if flow.isConnecting, let host = flow.host {
            HStack(spacing: 12) {
                ProgressView()
                Text("Joining \(host.sessionName)…")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button("Cancel", action: onCancel).buttonStyle(.glass)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private func failureCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(message, systemImage: "wifi.exclamationmark")
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 10) {
                Button("Try again", systemImage: "arrow.clockwise", action: onRetry)
                    .buttonStyle(.glassProminent)
                Button("Pick another", action: onCancel)
                    .buttonStyle(.glass)
            }
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(Color(paletteIndex: 0).opacity(0.2)), in: .rect(cornerRadius: AppTheme.Radius.card))
    }
}

/// "Nobody nearby?" help: where the Local Network switch lives, with a button straight to the app's settings.
/// Shared by the join screen (no hosts found) and the host's lobby (nobody joined).
struct LocalNetworkHelpCard: View {
    let title: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: "wifi.exclamationmark")
                .font(.subheadline.weight(.semibold))
            Text("Turn on Settings > Privacy & Security > Local Network > Local Games, and keep Wi-Fi and Bluetooth on. Phones should be close together.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Settings", systemImage: "gear") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.glass)
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(Color(paletteIndex: 5).opacity(0.2)), in: .rect(cornerRadius: AppTheme.Radius.card))
    }
}

private struct HostRow: View {
    let host: DiscoveredHost
    let isConnecting: Bool
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AppTheme.Spacing.m) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color(paletteIndex: 1))
                    .frame(width: 52, height: 52)
                    .background(Color(paletteIndex: 1).gradient.opacity(0.3), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(host.sessionName)
                        .font(.headline)
                        .fontDesign(.rounded)
                        .foregroundStyle(Color.primary)
                    Text("Hosted by \(host.peer.displayName)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if isConnecting {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.right.circle.fill")
                        .font(.title2)
                        .foregroundStyle(AppTheme.accent)
                }
            }
            .padding(AppTheme.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect(cornerRadius: AppTheme.Radius.card))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: AppTheme.Radius.card))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.5 : 1)
        .accessibilityLabel(Text("Join \(host.sessionName), hosted by \(host.peer.displayName)"))
    }
}

/// Expanding rings around an antenna while searching.
struct RadarView: View {
    @State private var expanding = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .stroke(AppTheme.accent.opacity(0.5), lineWidth: 3)
                    .scaleEffect(expanding ? 1 : 0.25)
                    .opacity(expanding ? 0 : 0.9)
                    .animation(reduceMotion ? nil : Animation.easeOut(duration: 2.4).repeatForever(autoreverses: false)
                        .delay(Double(i) * 0.8), value: expanding)
            }
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
                .frame(width: 96, height: 96)
                .glassEffect(.regular, in: .circle)
        }
        .frame(width: 220, height: 220)
        .onAppear { expanding = true }
        .accessibilityHidden(true)
    }
}
#endif
