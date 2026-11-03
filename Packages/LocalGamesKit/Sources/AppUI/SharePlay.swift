#if os(iOS)
import Combine
import GroupActivities
import Networking
import SwiftUI

/// Connects the app to SharePlay: watches whether this phone is on a FaceTime call (`GroupStateObserver`),
/// starts `PlayTogetherActivity` for a host, and listens for group sessions from launch on. A session whose
/// host token this phone made opens a hosted lobby; any other one (a friend's invite accepted from the system
/// SharePlay prompt) joins that friend's game straight away, with no browsing screen.
///
/// Tokens this phone made are kept in `UserDefaults`, so if the host's app is relaunched while SharePlay is still
/// on, it rejoins as the host instead of waiting for itself.
@MainActor
@Observable
final class SharePlayController {
    /// True while this phone is on a FaceTime (or other SharePlay-capable) call.
    private(set) var isInCall = false
    /// True while asking the system to start SharePlay.
    private(set) var isStarting = false
    /// A problem to show once.
    var errorMessage: String?
    /// True while a friend's SharePlay invite waits for this phone's first-launch welcome (name) to be done.
    private(set) var needsWelcome = false

    /// An invite that arrived before the player picked a name. Joining it is held until the welcome closes, so
    /// the host's lobby shows the name they typed instead of the random one.
    @ObservationIgnored private var pendingSession: GroupSession<PlayTogetherActivity>?

    @ObservationIgnored private let observer = GroupStateObserver()
    @ObservationIgnored private var eligibility: AnyCancellable?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private let defaults: UserDefaults

    private static let tokensKey = "sharePlay.hostTokens"
    private static let maxTokens = 10

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Starts watching the call state and listening for SharePlay sessions. Call once, at launch.
    func attach(_ model: AppModel) {
        guard listener == nil else { return }
        self.model = model
        isInCall = observer.isEligibleForGroupSession || Self.forcesCall
        eligibility = observer.$isEligibleForGroupSession
            .receive(on: DispatchQueue.main)
            .sink { [weak self] eligible in MainActor.assumeIsolated { self?.isInCall = eligible || Self.forcesCall } }
        listener = Task { [weak self] in
            for await session in PlayTogetherActivity.sessions() {
                self?.accept(session)
            }
        }
    }

    /// On a call: starts SharePlay for a new game this phone hosts. Everyone on the call gets the system prompt
    /// to join; this phone's lobby opens when the session arrives.
    func startOnCall(sessionName: String? = nil, gameID: String? = nil) async {
        guard let model, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        let activity = makeActivity(model, sessionName: sessionName, gameID: gameID)
        switch await activity.prepareForActivation() {
        case .activationPreferred:
            do {
                _ = try await activity.activate()
            } catch {
                errorMessage = "Couldn't start SharePlay. Check that SharePlay is on in Settings > Apps > FaceTime > SharePlay."
            }
        case .activationDisabled:
            errorMessage = "SharePlay is off for this call. You can still host for phones nearby."
        case .cancelled:
            break
        @unknown default:
            break
        }
    }

    /// DEBUG only: launch with `-LGForceFaceTimeCall` to see the on-call UI without a real call.
    private static var forcesCall: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-LGForceFaceTimeCall")
        #else
        false
        #endif
    }

    private func makeActivity(_ model: AppModel, sessionName: String?, gameID: String?) -> PlayTogetherActivity {
        let name = sessionName.flatMap { PlayerProfile.sanitizedText($0, maxLength: AppModel.maxSessionNameLength) }
            ?? model.profile.defaultSessionName
        let activity = PlayTogetherActivity(hostName: model.profile.name, sessionName: name, gameID: gameID)
        rememberToken(activity.hostToken)
        return activity
    }

    /// Joins the invite held back for the welcome sheet, if there is one. Home calls this when the welcome closes.
    func resumePending() {
        needsWelcome = false
        guard let session = pendingSession else { return }
        pendingSession = nil
        accept(session)
    }

    private func accept(_ session: GroupSession<PlayTogetherActivity>) {
        guard let model else { return }
        // First launch straight from a friend's invite: ask for a name first, then join.
        if !ProfileConfirmation.isConfirmed() {
            pendingSession = session
            needsWelcome = true
            return
        }
        let activity = session.activity
        // Already playing this very game (e.g. the same session handed over twice): keep going.
        if let current = model.sharePlayTransport, current.isRunning, current.hostToken == activity.hostToken { return }
        let isHost = hostTokens.contains(activity.hostToken.uuidString)
        if model.activeSession != nil { model.leaveSession() }
        let transport = SharePlayTransport(channel: GroupSessionChannel(session: session), role: isHost ? .host : .client,
                                           displayName: model.profile.name, hostToken: activity.hostToken,
                                           hostName: activity.hostName)
        if isHost {
            model.hostOverSharePlay(transport, sessionName: activity.sessionName, gameID: activity.gameID)
        } else {
            model.joinOverSharePlay(transport)
        }
    }

    private var hostTokens: [String] { defaults.stringArray(forKey: Self.tokensKey) ?? [] }

    private func rememberToken(_ token: UUID) {
        let tokens = (hostTokens.filter { $0 != token.uuidString } + [token.uuidString]).suffix(Self.maxTokens)
        defaults.set(Array(tokens), forKey: Self.tokensKey)
    }
}

/// Home's "You're on FaceTime" card, shown only while this phone is on a call: one Play on FaceTime button that
/// starts SharePlay for everyone on the call. Off a call there is no card at all; the only way to start SharePlay
/// is from a live call. A cream card (content, not glass) with the sage button as Home's call-to-action.
struct SharePlayCard: View {
    let controller: SharePlayController

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
                SaucerTile(systemImage: "shareplay", tint: AppTheme.Accent.sage, size: 44)
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                    Text("You're on FaceTime")
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                    Text("Start a game and everyone on the call can join, wherever they are. Each person needs KTG.")
                        .textRole(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button {
                Task { await controller.startOnCall() }
            } label: {
                Label(controller.isStarting ? "Starting\u{2026}" : "Play on FaceTime", systemImage: "shareplay")
                    .contentTransition(.opacity)
            }
            .buttonStyle(.capsulePrimary(tint: AppTheme.Accent.sage, label: AppTheme.Label.onSage, fullWidth: true))
            .disabled(controller.isStarting)
            Text("Or tap any game below to start it for everyone.")
                .font(.footnote)
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}

/// "On FaceTime" capsule shown in a lobby played over SharePlay: a solid sage capsule.
struct SharePlayBadge: View {
    var body: some View {
        Label("On FaceTime", systemImage: "shareplay")
            .textRole(.chip)
            .foregroundStyle(AppTheme.Label.onSage)
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.vertical, 6)
            .background(AppTheme.Accent.sage, in: .capsule)
            .accessibilityLabel(Text("Playing over FaceTime with SharePlay"))
    }
}
#endif
