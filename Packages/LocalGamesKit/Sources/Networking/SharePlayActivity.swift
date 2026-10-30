#if canImport(GroupActivities) && os(iOS)
import Combine
import CoreTransferable
import Foundation
import GroupActivities

/// The SharePlay activity "play Local Games together". Starting it on a FaceTime call (or from the share sheet,
/// which can start SharePlay over Messages) offers everyone on the call to open the app straight into the
/// host's lobby. It carries the host election token (see `SharePlayTransport`); everything else happens over
/// the group session's messengers.
///
/// `Transferable` so a `ShareLink` can start it outside a call (GroupActivities supplies the representation).
public struct PlayTogetherActivity: GroupActivity, Transferable {
    /// Fixed identifier; see `SharePlayService.activityIdentifier`.
    public static var activityIdentifier: String { SharePlayService.activityIdentifier }

    /// Random token made by the phone that starts the activity; that phone hosts.
    public var hostToken: UUID
    /// The host's player name (names the host's peer on every phone).
    public var hostName: String
    /// The session name shown in the SharePlay invite and the lobby.
    public var sessionName: String
    /// A game already picked when the activity was started, if any.
    public var gameID: String?

    /// Creates an activity with a fresh host token.
    public init(hostName: String, sessionName: String, gameID: String? = nil, hostToken: UUID = UUID()) {
        self.hostToken = hostToken
        self.hostName = hostName
        self.sessionName = sessionName
        self.gameID = gameID
    }

    /// What the system shows in the SharePlay invite and banner.
    public var metadata: GroupActivityMetadata {
        var meta = GroupActivityMetadata()
        meta.title = sessionName
        meta.subtitle = "Local Games"
        meta.type = .generic
        return meta
    }
}

/// `SharePlayChannel` over a real `GroupSession`: one reliable and one unreliable `GroupSessionMessenger`
/// (unreliable delivery is iOS 16+, always available on iOS 26), participant updates and the session state,
/// all marshalled onto the main actor in arrival order.
@MainActor
public final class GroupSessionChannel: SharePlayChannel {
    /// The underlying group session.
    public let session: GroupSession<PlayTogetherActivity>
    /// Event sink.
    public var onEvent: ((SharePlayChannelEvent) -> Void)?

    private let reliable: GroupSessionMessenger
    private let unreliable: GroupSessionMessenger
    private var participants: [UUID: Participant] = [:]
    private var active: Set<UUID> = []
    private var subscriptions: Set<AnyCancellable> = []
    private var tasks: [Task<Void, Never>] = []
    private var joined = false
    private var finished = false

    /// Wraps `session` (not joined until `join()`).
    public init(session: GroupSession<PlayTogetherActivity>) {
        self.session = session
        self.reliable = GroupSessionMessenger(session: session, deliveryMode: .reliable)
        self.unreliable = GroupSessionMessenger(session: session, deliveryMode: .unreliable)
    }

    /// This device's participant id.
    public var localParticipant: UUID { session.localParticipant.id }

    /// Participants in the session, as last reported.
    public var activeParticipants: Set<UUID> { active }

    /// Starts listening (participants, state, both messengers) and joins the session.
    public func join() {
        guard !joined else { return }
        joined = true
        remember(session.activeParticipants)
        session.$activeParticipants
            .receive(on: DispatchQueue.main)
            .sink { [weak self] set in
                MainActor.assumeIsolated {
                    guard let self, !self.finished else { return }
                    self.remember(set)
                    self.onEvent?(.participantsChanged(self.active))
                }
            }
            .store(in: &subscriptions)
        session.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated {
                    guard let self, !self.finished, case let .invalidated(reason) = state else { return }
                    self.finish()
                    self.onEvent?(.ended(reason: String(describing: reason)))
                }
            }
            .store(in: &subscriptions)
        for messenger in [reliable, unreliable] {
            tasks.append(Task { [weak self] in
                for await (data, context) in messenger.messages(of: Data.self) {
                    guard let self, !self.finished else { return }
                    self.participants[context.source.id] = context.source
                    self.onEvent?(.message(data, from: context.source.id))
                }
            })
        }
        session.join()
    }

    /// Sends to the given participants (unknown ids are skipped).
    public func send(_ data: Data, to ids: Set<UUID>, reliable isReliable: Bool,
                     completion: @escaping @MainActor (Error?) -> Void) {
        let targets = Set(ids.compactMap { participants[$0] })
        guard !finished, !targets.isEmpty else { return }
        let done = CompletionBox(completion)
        (isReliable ? reliable : unreliable).send(data, to: .only(targets)) { error in
            guard let error else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { done.run(error) } }
        }
    }

    /// Leaves the session (others stay in it).
    public func leave() {
        guard !finished else { return }
        finish()
        session.leave()
    }

    /// Ends the session for everyone.
    public func end() {
        guard !finished else { return }
        finish()
        session.end()
    }

    private func remember(_ set: Set<Participant>) {
        for p in set { participants[p.id] = p }
        active = Set(set.map(\.id))
    }

    private func finish() {
        finished = true
        subscriptions.removeAll()
        for task in tasks { task.cancel() }
        tasks.removeAll()
    }
}

/// Lets a main-actor completion cross to the messenger's callback queue; only ever run on the main actor.
private final class CompletionBox: @unchecked Sendable {
    private let body: @MainActor (Error?) -> Void
    init(_ body: @escaping @MainActor (Error?) -> Void) { self.body = body }
    @MainActor func run(_ error: Error?) { body(error) }
}
#endif
