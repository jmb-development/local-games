import Foundation

/// How much made-up lag to add to nearby play, to feel what a FaceTime (SharePlay) game is like with phones in
/// one room. A testing aid: SharePlay messages go through Apple's servers, so they arrive later, less evenly and
/// now and then not at all, where the local radio is near instant.
public enum SimulatedLag: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case off
    /// A typical FaceTime call: about 150 ms each way (120 plus up to 60 more), with the odd real-time update lost.
    case faceTime
    /// A poor call: about 375 ms each way (300 plus up to 150 more), with more updates lost.
    case rough

    public var id: String { rawValue }

    /// Shown in the picker.
    public var title: String {
        switch self {
        case .off: return "Off"
        case .faceTime: return "Like FaceTime"
        case .rough: return "Bad connection"
        }
    }

    /// The delay and loss this phone adds to what it sends (both phones add it, so each direction gets it once).
    public var settings: LaggedTransport.Settings? {
        switch self {
        case .off: return nil
        case .faceTime: return .init(latency: 0.12, jitter: 0.06, unreliableDrop: 0.02)
        case .rough: return .init(latency: 0.30, jitter: 0.15, unreliableDrop: 0.08)
        }
    }
}

/// Wraps a transport and holds back everything this phone sends by a delay, to play over the local radio as if
/// over a slow link. Reliable messages keep their order (each waits for the one before it); unreliable ones get
/// their own random delay, so they can arrive out of order, and some are dropped. Incoming messages and
/// connection changes pass straight through: the phone at the other end adds its own delay to what it sends.
@MainActor
public final class LaggedTransport: Transport {
    public struct Settings: Hashable, Sendable {
        /// Seconds added to every message.
        public var latency: TimeInterval
        /// Up to this many more seconds, picked at random per message.
        public var jitter: TimeInterval
        /// Chance that an unreliable message is dropped.
        public var unreliableDrop: Double

        public init(latency: TimeInterval, jitter: TimeInterval, unreliableDrop: Double) {
            self.latency = latency
            self.jitter = jitter
            self.unreliableDrop = unreliableDrop
        }
    }

    public let base: any Transport
    public let settings: Settings
    private var rng: SystemRandomNumberGenerator
    /// The last reliable send still waiting, so the next one goes after it.
    private var reliableTail: Task<Void, Never>?
    private var pending: [UUID: Task<Void, Never>] = [:]

    public init(wrapping base: any Transport, settings: Settings) {
        self.base = base
        self.settings = settings
        rng = SystemRandomNumberGenerator()
    }

    public var localPeer: PeerID { base.localPeer }
    public var connectedPeers: [PeerID] { base.connectedPeers }
    public var onEvent: ((TransportEvent) -> Void)? {
        get { base.onEvent }
        set { base.onEvent = newValue }
    }
    public var lastError: String? { base.lastError }

    public func send(_ data: Data, to peers: [PeerID], mode: SendMode) throws {
        // Refuse a peer that isn't there now, as the real transport would.
        let connected = Set(base.connectedPeers)
        if let missing = peers.first(where: { !connected.contains($0) }) { throw TransportError.notConnected(missing) }
        later(mode) { [weak self] in
            guard let self else { return }
            // Gone in the meantime: lost, like a message in flight when a link drops.
            let still = peers.filter { self.base.connectedPeers.contains($0) }
            guard !still.isEmpty else { return }
            try? self.base.send(data, to: still, mode: mode)
        }
    }

    public func broadcast(_ data: Data, mode: SendMode) {
        later(mode) { [weak self] in self?.base.broadcast(data, mode: mode) }
    }

    public func start() { base.start() }

    public func stop() {
        cancelPending()
        base.stop()
    }

    /// Sends whatever is still held back at once (a goodbye must not be lost to the made-up lag), then stops.
    public func stopAfterFlushing() {
        flush()
        base.stopAfterFlushing()
    }

    public func reconnect(to peer: PeerID) { base.reconnect(to: peer) }

    public func restartDiscovery() { base.restartDiscovery() }

    // MARK: Holding back

    /// What is held back, in send order.
    private var waiting: [(id: UUID, deliver: @MainActor () -> Void)] = []

    private func later(_ mode: SendMode, _ deliver: @escaping @MainActor () -> Void) {
        if mode == .unreliable, settings.unreliableDrop > 0, Double.random(in: 0..<1, using: &rng) < settings.unreliableDrop {
            return
        }
        let delay = settings.latency + (settings.jitter > 0 ? Double.random(in: 0..<settings.jitter, using: &rng) : 0)
        let deadline = ContinuousClock.now.advanced(by: .nanoseconds(Int64(delay * 1_000_000_000)))
        let id = UUID()
        waiting.append((id, deliver))
        let previous = mode == .reliable ? reliableTail : nil
        let task = Task { @MainActor [weak self] in
            await previous?.value
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard let self, !Task.isCancelled, let index = self.waiting.firstIndex(where: { $0.id == id }) else { return }
            let deliver = self.waiting.remove(at: index).deliver
            self.pending[id] = nil
            deliver()
        }
        pending[id] = task
        if mode == .reliable { reliableTail = task }
    }

    /// Messages still held back.
    public var heldBack: Int { waiting.count }

    private func flush() {
        let queued = waiting
        cancelPending()
        for item in queued { item.deliver() }
    }

    private func cancelPending() {
        for task in pending.values { task.cancel() }
        pending = [:]
        waiting = []
        reliableTail = nil
    }
}
