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
    /// Phones in one room with no Wi-Fi network: peer-to-peer Wi-Fi (AWDL). Near instant, but about once a second
    /// nothing gets through for 100–200 ms and then it all arrives at once, and the odd update is lost.
    case peerToPeer

    public var id: String { rawValue }

    /// Shown in the picker.
    public var title: String {
        switch self {
        case .off: return "Off"
        case .faceTime: return "Like FaceTime"
        case .rough: return "Bad connection"
        case .peerToPeer: return "Like no Wi-Fi"
        }
    }

    /// The delay and loss this phone adds to what it sends (both phones add it, so each direction gets it once).
    public var settings: LaggedTransport.Settings? {
        switch self {
        case .off: return nil
        case .faceTime: return .init(latency: 0.12, jitter: 0.06, unreliableDrop: 0.02)
        case .rough: return .init(latency: 0.30, jitter: 0.15, unreliableDrop: 0.08)
        case .peerToPeer: return .peerToPeer
        }
    }
}

/// Wraps a transport and holds back everything this phone sends by a delay, to play over the local radio as if
/// over a slow link. Reliable messages keep their order (each waits for the one before it); unreliable ones get
/// their own random delay, so they can arrive out of order, and some are dropped. With stalls set, everything sent
/// during a stall is held and arrives in a burst after it (`LinkModel` does the arithmetic). Incoming messages and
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
        /// Chance that the unreliable message after a lost one is lost too (losses come in runs); at most
        /// `unreliableDrop` has no effect.
        public var dropRun: Double
        /// Seconds from the end of one stall to the start of the next (picked at random in the range), or `nil` for
        /// no stalls. During a stall nothing gets through; what was sent arrives in a burst when it ends.
        public var stallEvery: ClosedRange<Double>?
        /// How long each stall lasts (seconds, picked at random in the range).
        public var stallLength: ClosedRange<Double>?

        public init(latency: TimeInterval, jitter: TimeInterval, unreliableDrop: Double, dropRun: Double = 0,
                    stallEvery: ClosedRange<Double>? = nil, stallLength: ClosedRange<Double>? = nil) {
            self.latency = latency
            self.jitter = jitter
            self.unreliableDrop = unreliableDrop
            self.dropRun = dropRun
            self.stallEvery = stallEvery
            self.stallLength = stallLength
        }

        /// Peer-to-peer Wi-Fi (AWDL) between phones with no Wi-Fi network. Assumed, not measured: AWDL time-shares
        /// the radio in scheduled windows and hops channels (Stute et al., MobiCom 2018), and the earlier Racing
        /// playtest saw updates "in bursts a tenth of a second or more apart". So: about 5 ms each way plus up to
        /// 10 ms of jitter, a 100–200 ms stall every 0.8–1.2 s with a burst after it, 3 % of unreliable messages lost,
        /// in short runs. Replace with measured numbers once two phones have logged real gaps.
        public static let peerToPeer = Settings(latency: 0.005, jitter: 0.01, unreliableDrop: 0.03, dropRun: 0.25,
                                                stallEvery: 0.8...1.2, stallLength: 0.1...0.2)
    }

    public let base: any Transport
    public let settings: Settings
    private var link: LinkModel
    /// Link time 0 (see `LinkModel`).
    private let opened = ContinuousClock.now
    /// The last reliable send still waiting, so the next one goes after it.
    private var reliableTail: Task<Void, Never>?
    private var pending: [UUID: Task<Void, Never>] = [:]

    public init(wrapping base: any Transport, settings: Settings) {
        self.base = base
        self.settings = settings
        link = LinkModel(settings: settings, seed: UInt64.random(in: .min ... .max))
    }

    public var localPeer: PeerID { base.localPeer }
    public var connectedPeers: [PeerID] { base.connectedPeers }
    public var onEvent: ((TransportEvent) -> Void)? {
        get { base.onEvent }
        set { base.onEvent = newValue }
    }
    public var lastError: String? { base.lastError }
    public var discoveryProblem: DiscoveryProblem? { base.discoveryProblem }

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
    public func reconnect(to peer: PeerID, game: String?) { base.reconnect(to: peer, game: game) }
    public var followsGame: Bool { base.followsGame }
    public func sees(game: String?) -> Bool { base.sees(game: game) }
    public func giveUp(on host: PeerID) { base.giveUp(on: host) }
    public var claim: HostClaim? {
        get { base.claim }
        set { base.claim = newValue }
    }
    public var onRival: ((HostClaim) -> Void)? {
        get { base.onRival }
        set { base.onRival = newValue }
    }
    public func watchForRivals(_ watch: Bool) { base.watchForRivals(watch) }
    public func keepGameGoing() { base.keepGameGoing() }

    public func restartDiscovery() { base.restartDiscovery() }
    public func setDiscoverable(_ discoverable: Bool) { base.setDiscoverable(discoverable) }
    public var canPauseDiscovery: Bool { base.canPauseDiscovery }

    // MARK: Holding back

    /// What is held back, in send order.
    private var waiting: [(id: UUID, deliver: @MainActor () -> Void)] = []

    private func later(_ mode: SendMode, _ deliver: @escaping @MainActor () -> Void) {
        let elapsed = opened.duration(to: .now)
        let now = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
        guard let arrival = link.deliveryTime(sentAt: now, reliable: mode == .reliable) else { return }
        let deadline = opened.advanced(by: .nanoseconds(Int64(arrival * 1_000_000_000)))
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
