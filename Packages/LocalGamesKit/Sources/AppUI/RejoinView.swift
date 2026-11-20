#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// Home's "Rejoin Ava's game?" card: a big Rejoin button and a quiet Not now. Shown while `AppModel.rejoinOffer`
/// is set (this phone was in that game less than ten minutes ago and the app was closed or lost the host).
struct RejoinCard: View {
    let record: RejoinRecord
    let onRejoin: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.m) {
            HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
                SaucerTile(systemImage: "arrow.uturn.backward", tint: AppTheme.Accent.terracotta, size: 56)
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                    Text(record.question)
                        .font(.title2.weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("You were playing a moment ago. Your seat may still be waiting.")
                        .textRole(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: onRejoin) {
                Label("Rejoin", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(.bigPrimary)
            .accessibilityLabel(Text(record.question))
            Button("Not now", action: onDismiss)
                .buttonStyle(.capsuleSecondary)
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(raised: true)
        .accessibilityElement(children: .contain)
    }
}

/// Finds the host of the rejoin record nearby (by its advertised `PlayerID`, `RejoinRecord.host(in:)`), asks to
/// join it at once and hands over to `AppModel.join(..., rejoining:)`. The host puts this phone back into its
/// match while the seat is still held, otherwise into the lobby for the next round (with a note saying so).
struct RejoinView: View {
    let model: AppModel
    @State private var record: RejoinRecord?
    @State private var browser: MultipeerTransport?
    @State private var invited: DiscoveredHost?
    @State private var handedOff = false
    @State private var searchedLong = false

    /// How long to look before saying the game can't be found.
    static let notFoundDelay: Duration = .seconds(20)

    var body: some View {
        // Scrolls only when large text makes it taller than the screen.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AppBackground() }
        .navigationTitle("Rejoin")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: start)
        .onDisappear(perform: stop)
        .onChange(of: browser?.discoveredHosts) { _, _ in tryJoin() }
        .onChange(of: browser?.joinState) { _, state in handle(state) }
        .task {
            try? await Task.sleep(for: Self.notFoundDelay)
            if !Task.isCancelled { searchedLong = true }
        }
    }

    private var name: String { record?.sessionName ?? "the game" }

    private var content: some View {
        VStack(spacing: AppTheme.Spacing.l) {
            RadarView()
            VStack(spacing: AppTheme.Spacing.xs) {
                Text(invited == nil ? "Looking for \(name)\u{2026}" : "Joining \(name)\u{2026}")
                    .textRole(.display)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text("Keep your phone close to the host's phone.")
                    .textRole(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if searchedLong, invited == nil {
                InfoCard(systemImage: "magnifyingglass", tint: AppTheme.Accent.duckEgg,
                         title: "Can't find \(name)",
                         message: "The game may have ended. You can join or host a new one from home.") {
                    Button("Back to home", systemImage: "house.fill") {
                        model.dismissRejoinOffer()
                        model.path = []
                    }
                    .buttonStyle(.capsuleSecondary)
                }
                .transition(.opacity)
            }
        }
        .padding(AppTheme.Spacing.xl)
    }

    private func start() {
        guard browser == nil else { return }
        record = record ?? model.rejoinOffer
        let transport = MultipeerTransport(displayName: model.profile.name, role: .client)
        transport.start()
        browser = transport
        handedOff = false
        invited = nil
    }

    private func stop() {
        guard !handedOff else { return }
        browser?.stop()
        browser = nil
    }

    /// Invites the record's host as soon as it shows up (one invitation at a time).
    private func tryJoin() {
        guard !handedOff, invited == nil, let browser, let record,
              let host = record.host(in: browser.discoveredHosts) else { return }
        invited = host
        browser.invite(host)
        handle(browser.joinState)
    }

    private func handle(_ state: MultipeerTransport.JoinState?) {
        guard let state, let browser, let record, !handedOff else { return }
        switch state {
        case let .connected(peer):
            guard invited?.peer == peer else { return }
            handedOff = true
            model.join(transport: browser, host: peer, rejoining: record)
        case .failed:
            // Try again a moment later: the host may still be getting its radio back.
            invited = nil
            Task {
                try? await Task.sleep(for: .seconds(1))
                tryJoin()
            }
        case .idle, .inviting:
            break
        }
    }
}
#endif
