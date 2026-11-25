import Foundation
import GameCore

/// A simulated local network for tests and solo play: linked `InMemoryTransport`s on one device.
///
/// By default delivery is **synchronous** (a `send` delivers inside the call) with zero latency and no loss,
/// which keeps tests simple. Options add latency, jitter and seeded, deterministic loss for unreliable sends.
///
///     let net = InMemoryNetwork(peerCount: 3)
///     let host = HostSession(transport: net[0], me: ava, sessionName: "Table", games: games)
///     let client = ClientSession(transport: net[1], me: ben, games: games)
///
/// With `autoConnect` (the default) every started transport connects to every other started transport,
/// like a MultipeerConnectivity mesh. Use `connect(_:to:)` / `disconnect(_:)` to simulate joins and drops.
@MainActor
public final class InMemoryNetwork {
    /// Behaviour knobs.
    public struct Options: Sendable {
        /// Delay before a message is delivered, in seconds. 0 = synchronous delivery.
        public var latency: TimeInterval
        /// Extra random delay (0..<jitter seconds) added to unreliable messages so they can reorder.
        public var unreliableJitter: TimeInterval
        /// Probability (0...1) that an unreliable message is silently dropped.
        public var dropProbability: Double
        /// Seed for the drop/jitter generator, so runs are reproducible.
        public var seed: UInt64
        /// Connect every started transport to every other started transport automatically.
        public var autoConnect: Bool

        /// Creates options. Defaults: synchronous, lossless, auto-connecting.
        public init(latency: TimeInterval = 0, unreliableJitter: TimeInterval = 0, dropProbability: Double = 0,
                    seed: UInt64 = 1, autoConnect: Bool = true) {
            self.latency = latency
            self.unreliableJitter = unreliableJitter
            self.dropProbability = dropProbability
            self.seed = seed
            self.autoConnect = autoConnect
        }
    }

    /// Counters for assertions in tests.
    public struct Stats: Hashable, Sendable {
        /// Messages handed to the network on the reliable channel.
        public var reliableSent = 0
        /// Messages handed to the network on the unreliable channel.
        public var unreliableSent = 0
        /// Unreliable messages dropped by the simulated loss.
        public var dropped = 0
        /// Messages delivered to a receiver.
        public var delivered = 0
    }

    let hub: InMemoryHub
    /// All transports created by this network, in creation order.
    public private(set) var transports: [InMemoryTransport] = []

    /// Creates `peerCount` transports named `peer1`, `peer2`, … (not started yet; sessions start them).
    public init(peerCount: Int = 0, options: Options = Options()) {
        hub = InMemoryHub(options: options)
        for i in 0..<peerCount { addPeer(named: "peer\(i + 1)") }
    }

    /// The `index`-th transport.
    public subscript(index: Int) -> InMemoryTransport { transports[index] }

    /// The options in effect. Changing them affects later sends.
    public var options: Options {
        get { hub.options }
        set { hub.options = newValue }
    }

    /// Message counters.
    public var stats: Stats { hub.stats }

    /// Messages scheduled for delayed delivery that have not arrived (or been discarded) yet.
    public var inFlightCount: Int { hub.inFlight }

    /// Adds a new peer. It joins the mesh when started (if `autoConnect`) or via `connect(_:to:)`.
    @discardableResult
    public func addPeer(named name: String? = nil) -> InMemoryTransport {
        let id = PeerID(name ?? "peer\(transports.count + 1)")
        precondition(hub.transport(id) == nil, "duplicate peer \(id)")
        let t = InMemoryTransport(localPeer: id, hub: hub)
        hub.register(t)
        transports.append(t)
        return t
    }

    /// Links two transports (both get `.peerConnected`). Both must be started. No-op if already linked.
    public func connect(_ a: InMemoryTransport, to b: InMemoryTransport) {
        hub.link(a.localPeer, b.localPeer)
    }

    /// Drops every link of `transport` (both sides get `.peerDisconnected`), as if it walked out of range.
    /// The transport stays started and can be reconnected with `connect(_:to:)`.
    public func disconnect(_ transport: InMemoryTransport) {
        hub.unlinkAll(transport.localPeer)
    }

    /// Drops the single link between `a` and `b`.
    public func disconnect(_ a: InMemoryTransport, from b: InMemoryTransport) {
        hub.unlink(a.localPeer, b.localPeer)
    }

    /// Waits until every delayed message has been delivered or discarded (bounded by `timeout`), then yields
    /// a few times so main-actor work triggered by those deliveries can finish.
    public func settle(timeout: TimeInterval = 5) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .milliseconds(Int(timeout * 1000)))
        while hub.inFlight > 0, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }
        for _ in 0..<10 { await Task.yield() }
    }
}

/// Shared delivery engine. Holds transports weakly so a session can keep its transport alive without the
/// `InMemoryNetwork` facade (used by `HostSession.solo`).
@MainActor
final class InMemoryHub {
    struct Link: Hashable {
        let a: PeerID, b: PeerID
        init(_ x: PeerID, _ y: PeerID) { if x < y { a = x; b = y } else { a = y; b = x } }
    }
    struct Directed: Hashable { let from: PeerID, to: PeerID }
    private final class WeakBox { weak var value: InMemoryTransport?; init(_ v: InMemoryTransport) { value = v } }

    var options: InMemoryNetwork.Options
    var stats = InMemoryNetwork.Stats()
    private var transports: [PeerID: WeakBox] = [:]
    private var order: [PeerID] = []
    private var links: [Link: Int] = [:]          // link -> epoch (bumped on every reconnect)
    private var epochCounter = 0
    private var reliableTails: [Directed: Task<Void, Never>] = [:]
    private var rng: GameRNG
    private(set) var inFlight = 0

    init(options: InMemoryNetwork.Options) {
        self.options = options
        self.rng = GameRNG(seed: options.seed)
    }

    func register(_ t: InMemoryTransport) {
        transports[t.localPeer] = WeakBox(t)
        order.append(t.localPeer)
    }

    func transport(_ id: PeerID) -> InMemoryTransport? { transports[id]?.value }

    func neighbors(of id: PeerID) -> [PeerID] {
        order.filter { $0 != id && links[Link(id, $0)] != nil }
    }

    func isLinked(_ a: PeerID, _ b: PeerID) -> Bool { links[Link(a, b)] != nil }

    /// Called when a transport starts: join the mesh if auto-connecting.
    func started(_ id: PeerID) {
        guard options.autoConnect else { return }
        for other in order where other != id && transport(other)?.isStarted == true { link(id, other) }
    }

    func link(_ a: PeerID, _ b: PeerID) {
        guard a != b, links[Link(a, b)] == nil,
              let ta = transport(a), let tb = transport(b), ta.isStarted, tb.isStarted else { return }
        epochCounter += 1
        links[Link(a, b)] = epochCounter
        ta.emit(.peerConnected(b))
        tb.emit(.peerConnected(a))
    }

    func unlink(_ a: PeerID, _ b: PeerID) {
        guard links.removeValue(forKey: Link(a, b)) != nil else { return }
        reliableTails[Directed(from: a, to: b)] = nil
        reliableTails[Directed(from: b, to: a)] = nil
        transport(a)?.emit(.peerDisconnected(b))
        transport(b)?.emit(.peerDisconnected(a))
    }

    func unlinkAll(_ id: PeerID) {
        for other in neighbors(of: id) { unlink(id, other) }
    }

    private func nextUnit() -> Double { Double(rng.next() >> 11) / Double(UInt64(1) << 53) }

    func send(_ data: Data, from: PeerID, to: PeerID, mode: SendMode) {
        guard let epoch = links[Link(from, to)] else { return }
        if mode == .reliable { stats.reliableSent += 1 } else { stats.unreliableSent += 1 }
        if mode == .unreliable, options.dropProbability > 0, nextUnit() < options.dropProbability {
            stats.dropped += 1
            return
        }
        var delay = options.latency
        if mode == .unreliable, options.unreliableJitter > 0 { delay += nextUnit() * options.unreliableJitter }
        guard delay > 0 else {
            deliver(data, from: from, to: to, epoch: epoch)
            return
        }
        inFlight += 1
        let deadline = ContinuousClock.now.advanced(by: .nanoseconds(Int64(delay * 1_000_000_000)))
        if mode == .reliable {
            // Chain reliable deliveries per direction so they always arrive in send order.
            let key = Directed(from: from, to: to)
            let previous = reliableTails[key]
            reliableTails[key] = Task { [weak self] in
                await previous?.value
                try? await Task.sleep(until: deadline, clock: .continuous)
                self?.finishDelayed(data, from: from, to: to, epoch: epoch)
            }
        } else {
            Task { [weak self] in
                try? await Task.sleep(until: deadline, clock: .continuous)
                self?.finishDelayed(data, from: from, to: to, epoch: epoch)
            }
        }
    }

    private func finishDelayed(_ data: Data, from: PeerID, to: PeerID, epoch: Int) {
        inFlight -= 1
        deliver(data, from: from, to: to, epoch: epoch)
    }

    private func deliver(_ data: Data, from: PeerID, to: PeerID, epoch: Int) {
        // A message in flight across a link that dropped (or was re-made since) is lost, like on a real radio.
        guard links[Link(from, to)] == epoch, let target = transport(to), target.isStarted else { return }
        stats.delivered += 1
        target.emit(.message(data, from: from))
    }
}

/// One endpoint of an `InMemoryNetwork`. Create them through the network.
@MainActor
public final class InMemoryTransport: Transport {
    /// This endpoint's identity.
    public let localPeer: PeerID
    /// Event sink; invoked synchronously on the main actor.
    public var onEvent: ((TransportEvent) -> Void)?
    /// True between `start()` and `stop()`.
    public private(set) var isStarted = false
    /// When true, every emitted event is appended to `eventLog` (off by default to avoid unbounded growth).
    public var recordsEvents = false
    /// Events emitted while `recordsEvents` was on, in order (handy for assertions).
    public private(set) var eventLog: [TransportEvent] = []
    /// What the session last asked through `setDiscoverable` (a real radio would advertise only while true).
    /// Starts true, as a radio advertises from `start()`. Links are unaffected: tests check the state machine.
    public private(set) var isDiscoverable = true
    /// How many times `setDiscoverable` changed `isDiscoverable` (tests: no flapping).
    public private(set) var discoverableChanges = 0
    private let hub: InMemoryHub

    init(localPeer: PeerID, hub: InMemoryHub) {
        self.localPeer = localPeer
        self.hub = hub
    }

    /// Peers this endpoint is linked to.
    public var connectedPeers: [PeerID] { hub.neighbors(of: localPeer) }

    /// Delivers to each peer (synchronously when latency is 0). Throws `TransportError.notConnected` — before
    /// sending anything — if any destination is not linked.
    public func send(_ data: Data, to peers: [PeerID], mode: SendMode) throws {
        guard isStarted else { throw TransportError.notStarted }
        if let missing = peers.first(where: { !hub.isLinked(localPeer, $0) }) {
            throw TransportError.notConnected(missing)
        }
        for p in peers { hub.send(data, from: localPeer, to: p, mode: mode) }
    }

    /// Starts the endpoint and (with `autoConnect`) links it to every other started endpoint.
    public func start() {
        guard !isStarted else { return }
        isStarted = true
        hub.started(localPeer)
    }

    /// Drops every link and stops the endpoint.
    public func stop() {
        guard isStarted else { return }
        hub.unlinkAll(localPeer)
        isStarted = false
    }

    /// True: in-memory endpoints stand in for an advertising radio.
    public var canPauseDiscovery: Bool { true }

    /// Records the wish (see `isDiscoverable`).
    public func setDiscoverable(_ discoverable: Bool) {
        guard discoverable != isDiscoverable else { return }
        isDiscoverable = discoverable
        discoverableChanges += 1
    }

    func emit(_ event: TransportEvent) {
        if recordsEvents { eventLog.append(event) }
        onEvent?(event)
    }
}
