import Foundation

/// A simulated SharePlay group session for tests: linked `InMemorySharePlayChannel`s, the stand-in for
/// `GroupSessionChannel`, so `SharePlayTransport` + `HostSession`/`ClientSession` run end to end with `swift test`.
///
///     let call = InMemorySharePlayCall()
///     let token = UUID()
///     let host = SharePlayTransport(channel: call.addParticipant(), role: .host, displayName: "Ava",
///                                   hostToken: token, hostName: "Ava")
///
/// Delivery is synchronous by default. Set `holdsMessages` to queue messages instead and release them with
/// `deliverHeld(order:)` (reordering, loss), and `rejectUnreliable(over:)` to make the unreliable messenger refuse
/// large messages.
@MainActor
public final class InMemorySharePlayCall {
    /// A message waiting for `deliverHeld`.
    public struct HeldMessage {
        /// Raw frame.
        public let data: Data
        /// Sender.
        public let from: UUID
        /// Receiver.
        public let to: UUID
        /// Which messenger carried it.
        public let reliable: Bool
    }

    /// Every channel created, in order.
    public private(set) var channels: [InMemorySharePlayChannel] = []
    /// Participants currently joined.
    public private(set) var joined: Set<UUID> = []
    /// Queue messages instead of delivering them inside `send`.
    public var holdsMessages = false
    /// Messages queued while `holdsMessages` is on.
    public private(set) var held: [HeldMessage] = []
    /// Every message handed to the call: (bytes, reliable).
    public private(set) var sentLog: [(size: Int, reliable: Bool)] = []
    /// Unreliable sends larger than this fail (nil = no limit).
    public var unreliableSizeLimit: Int?

    /// Creates an empty call.
    public init() {}

    /// Adds a participant to the call (it joins the group session when its transport starts).
    public func addParticipant(id: UUID = UUID()) -> InMemorySharePlayChannel {
        let channel = InMemorySharePlayChannel(id: id, call: self)
        channels.append(channel)
        return channel
    }

    /// Ends the group session for everyone (like ending SharePlay from the system UI or hanging up).
    public func endForEveryone(reason: String? = "ended") {
        let members = channels.filter { joined.contains($0.localParticipant) }
        joined = []
        for c in members { c.receive(.ended(reason: reason)) }
    }

    /// Releases held messages; `order` maps the held list to the delivery order (default: as sent). Messages
    /// left out of `order` are lost.
    public func deliverHeld(order: (([HeldMessage]) -> [HeldMessage])? = nil) {
        let batch = held
        held = []
        for m in order?(batch) ?? batch { deliver(m) }
    }

    func join(_ channel: InMemorySharePlayChannel) {
        guard joined.insert(channel.localParticipant).inserted else { return }
        announceParticipants()
    }

    func leave(_ channel: InMemorySharePlayChannel) {
        guard joined.remove(channel.localParticipant) != nil else { return }
        announceParticipants()
    }

    func end(by channel: InMemorySharePlayChannel) {
        joined.remove(channel.localParticipant)
        endForEveryone(reason: "ended by \(channel.localParticipant)")
    }

    func send(_ data: Data, from: UUID, to: Set<UUID>, reliable: Bool) -> Error? {
        guard joined.contains(from) else { return TransportError.notStarted }
        sentLog.append((data.count, reliable))
        if !reliable, let limit = unreliableSizeLimit, data.count > limit {
            return TransportError.sendFailed("message too large")
        }
        for target in to.sorted(by: { $0.uuidString < $1.uuidString }) where joined.contains(target) {
            let m = HeldMessage(data: data, from: from, to: target, reliable: reliable)
            if holdsMessages { held.append(m) } else { deliver(m) }
        }
        return nil
    }

    private func deliver(_ m: HeldMessage) {
        guard joined.contains(m.to), let target = channels.first(where: { $0.localParticipant == m.to }) else { return }
        target.receive(.message(m.data, from: m.from))
    }

    private func announceParticipants() {
        let now = joined
        for c in channels where now.contains(c.localParticipant) { c.receive(.participantsChanged(now)) }
    }
}

/// One participant of an `InMemorySharePlayCall`.
@MainActor
public final class InMemorySharePlayChannel: SharePlayChannel {
    /// This participant.
    public let localParticipant: UUID
    /// Event sink.
    public var onEvent: ((SharePlayChannelEvent) -> Void)?
    private weak var call: InMemorySharePlayCall?
    /// True after `leave()` or `end()` was called on this channel.
    public private(set) var didLeave = false
    /// True after `end()` was called on this channel.
    public private(set) var didEnd = false

    init(id: UUID, call: InMemorySharePlayCall) {
        self.localParticipant = id
        self.call = call
    }

    /// Joined participants (empty until this one joins).
    public var activeParticipants: Set<UUID> {
        guard let call, call.joined.contains(localParticipant) else { return [] }
        return call.joined
    }

    /// Joins the call's group session.
    public func join() { call?.join(self) }

    /// Sends through the call; the completion runs at once.
    public func send(_ data: Data, to participants: Set<UUID>, reliable: Bool,
                     completion: @escaping @MainActor (Error?) -> Void) {
        completion(call?.send(data, from: localParticipant, to: participants, reliable: reliable))
    }

    /// Leaves the group session.
    public func leave() {
        didLeave = true
        call?.leave(self)
    }

    /// Ends the group session for everyone.
    public func end() {
        didLeave = true
        didEnd = true
        call?.end(by: self)
    }

    func receive(_ event: SharePlayChannelEvent) { onEvent?(event) }
}
