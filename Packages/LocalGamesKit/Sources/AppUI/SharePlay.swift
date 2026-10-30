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

    @ObservationIgnored private let observer = GroupStateObserver()
    @ObservationIgnored private var eligibility: AnyCancellable?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var shareActivity: PlayTogetherActivity?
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
        isInCall = observer.isEligibleForGroupSession
        eligibility = observer.$isEligibleForGroupSession
            .receive(on: DispatchQueue.main)
            .sink { [weak self] eligible in MainActor.assumeIsolated { self?.isInCall = eligible } }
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

    /// This player's name (the invite is titled with it); views key the share activity on it.
    var profileName: String? { model?.profile.name }

    /// The activity a `ShareLink` offers when not on a call (starts SharePlay over Messages or a new FaceTime
    /// call). Reused until a session starts, so the share sheet always gets the same token.
    func activityToShare() -> PlayTogetherActivity? {
        guard let model else { return nil }
        if let shareActivity, shareActivity.hostName == model.profile.name { return shareActivity }
        let activity = makeActivity(model, sessionName: nil, gameID: nil)
        shareActivity = activity
        return activity
    }

    private func makeActivity(_ model: AppModel, sessionName: String?, gameID: String?) -> PlayTogetherActivity {
        let name = sessionName.flatMap { PlayerProfile.sanitizedText($0, maxLength: AppModel.maxSessionNameLength) }
            ?? model.profile.defaultSessionName
        let activity = PlayTogetherActivity(hostName: model.profile.name, sessionName: name, gameID: gameID)
        rememberToken(activity.hostToken)
        return activity
    }

    private func accept(_ session: GroupSession<PlayTogetherActivity>) {
        guard let model else { return }
        let activity = session.activity
        // Already playing this very game (e.g. the same session handed over twice): keep going.
        if let current = model.sharePlayTransport, current.isRunning, current.hostToken == activity.hostToken { return }
        let isHost = hostTokens.contains(activity.hostToken.uuidString)
        if isHost, shareActivity?.hostToken == activity.hostToken { shareActivity = nil }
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

/// Home's "play over FaceTime" card: on a call, a big Play together button; otherwise how to start one, plus a
/// share button that starts SharePlay with chosen contacts (over Messages or a new FaceTime call).
struct SharePlayCard: View {
    let controller: SharePlayController
    /// Made outside `body` (making one remembers its host token in UserDefaults).
    @State private var shareActivity: PlayTogetherActivity?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(controller.isInCall ? "You're on a call" : "Play over FaceTime", systemImage: "shareplay")
                .font(.headline)
                .fontDesign(.rounded)
            Text(controller.isInCall
                 ? "Start a game and everyone on the call can jump in. Catch up while you play."
                 : "Start a FaceTime call with friends or family, then come back and tap Play together. Everyone needs Local Games.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if controller.isInCall {
                Button {
                    Task { await controller.startOnCall() }
                } label: {
                    Label("Play together", systemImage: "shareplay")
                }
                .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 2)))
                .disabled(controller.isStarting)
            } else if let activity = shareActivity {
                ShareLink(item: activity, preview: SharePreview(activity.sessionName, image: Image(systemName: "shareplay"))) {
                    Label("Invite with SharePlay", systemImage: "person.2.wave.2.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glass)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(Color(paletteIndex: 2).opacity(0.18)), in: .rect(cornerRadius: 22))
        .padding(.horizontal, 16)
        .animation(.snappy, value: controller.isInCall)
        .task(id: controller.profileName) { shareActivity = controller.activityToShare() }
    }
}

/// "On FaceTime" capsule shown in a lobby played over SharePlay.
struct SharePlayBadge: View {
    var body: some View {
        Label("On FaceTime", systemImage: "shareplay")
            .font(.subheadline.weight(.semibold))
            .fontDesign(.rounded)
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color(paletteIndex: 2).gradient, in: .capsule)
            .accessibilityLabel(Text("Playing over FaceTime with SharePlay"))
    }
}
#endif
