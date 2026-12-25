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
            errorMessage = "SharePlay is off for this call. You can still host for players nearby."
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

/// Home's call card, shown only while this phone is on a call: the shortest way from "we're on FaceTime" to "we're
/// both in a game". A sage band and a "On a FaceTime call" eyebrow mark it as live; three plain beats show what
/// happens (you start, they tap Join in FaceTime, you pick a game together); one big Play on FaceTime button does
/// it; and because the other person needs KTG too, "Send them KTG" sits right under it. Off a call there is no card:
/// SharePlay starts only from a live call. A cream card (content, not glass); the sage button is Home's one
/// call-to-action while on a call.
struct SharePlayCard: View {
    let controller: SharePlayController
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            HStack(spacing: AppTheme.Spacing.xs) {
                Circle()
                    .fill(AppTheme.Accent.sage)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text("On a call").textRole(.eyebrow)
                Spacer(minLength: 0)
            }
            HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
                SaucerTile(systemImage: "shareplay", tint: AppTheme.Accent.sage, size: 48)
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                    Text("Play with everyone on the call")
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("They tap Join at the top of the call and land in your lobby, wherever they are.")
                        .textRole(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            beats
            Button {
                Task { await controller.startOnCall() }
            } label: {
                Label(controller.isStarting ? "Starting\u{2026}" : "Play on the call", systemImage: "shareplay")
                    .contentTransition(.opacity)
                    .frame(minHeight: 36)
            }
            .buttonStyle(.capsulePrimary(tint: AppTheme.Accent.sage, label: AppTheme.Label.onSage, fullWidth: true))
            .disabled(controller.isStarting)
            .sensoryFeedback(.impact(weight: .light), trigger: controller.isStarting) { _, new in new }
            Divider().overlay(AppTheme.Line.hairline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppTheme.Spacing.s) {
                    inviteText
                    Spacer(minLength: 0)
                    InviteShareButton(title: "Send them KTG")
                        .fixedSize()
                }
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                    inviteText
                    InviteShareButton(title: "Send them KTG", fullWidth: true)
                }
            }
        }
        .padding(AppTheme.Spacing.m)
        .padding(.top, AppTheme.Spacing.xxs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Surface.card, in: shape)
        // Live: a sage band along the top edge, clipped to the card's curve.
        .overlay(alignment: .top) {
            Rectangle().fill(AppTheme.Accent.sage).frame(height: 4).accessibilityHidden(true)
        }
        .clipShape(shape)
        .glazeFinish(shape)
        .overlay { shape.strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
        .elevation(.resting)
        .accessibilityElement(children: .contain)
    }

    private var inviteText: some View {
        Text("Someone on the call doesn't have KTG?")
            .font(.ktg(.footnote))
            .foregroundStyle(AppTheme.Ink.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The three beats, as small numbered pills in a row (stacked at very large text).
    @ViewBuilder
    private var beats: some View {
        let layout = dynamicTypeSize > .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppTheme.Spacing.xxs))
            : AnyLayout(HStackLayout(alignment: .top, spacing: AppTheme.Spacing.xxs))
        layout {
            beat(1, "You start")
            beat(2, "They tap Join")
            beat(3, "Pick a game")
        }
        .accessibilityElement(children: .combine)
    }

    private func beat(_ number: Int, _ text: String) -> some View {
        HStack(spacing: AppTheme.Spacing.xxs) {
            Text("\(number)")
                .textRole(.badge)
                .foregroundStyle(AppTheme.Label.onSage)
                .frame(width: 18, height: 18)
                .background(AppTheme.Accent.sage, in: .circle)
            Text(text)
                .font(.ktg(.caption, weight: .semibold))
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.leading, AppTheme.Spacing.xxs)
        .padding(.trailing, AppTheme.Spacing.xs)
        .padding(.vertical, AppTheme.Spacing.xxs)
        .frame(maxWidth: dynamicTypeSize > .xxLarge ? nil : .infinity, alignment: .leading)
        .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
    }
}

/// "On FaceTime" capsule shown in a lobby played over SharePlay: a solid sage capsule.
struct SharePlayBadge: View {
    var body: some View {
        Label("On the call", systemImage: "shareplay")
            .textRole(.chip)
            .foregroundStyle(AppTheme.Label.onSage)
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.vertical, 6)
            .background(AppTheme.Accent.sage, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
            .accessibilityLabel(Text("Playing over the call with SharePlay"))
    }
}
#endif
