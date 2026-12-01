#if canImport(Network)
import Foundation
import GameCore
import Network
import Observation

/// Nearby play over Network.framework: Bonjour to find games, then one TCP connection per phone over peer-to-peer
/// Wi-Fi (the link AirDrop uses), never cellular. The only nearby radio since 1.1. It replaced MultipeerConnectivity,
/// which gave the app no say in how it connected and failed to join at all for two phones side by side at an
/// airport (issue 75).
///
/// What this does differently:
/// - **Routes.** `includePeerToPeer` and `prohibitedInterfaceTypes = [.cellular]`: a phone on cellular never spends
///   the attempt on an address the other phone can't reach. Infrastructure Wi-Fi stays allowed, so two phones on
///   the same network still connect the quick way.
/// - **Our timeouts and retries.** Each join attempt is one fresh connection with `attemptTimeout`, retried by
///   `InviteRetryPolicy`. Keep-alive probes notice a phone that walked away within about six seconds.
/// - **Real errors** in the log (`NetworkLog`) for every failed attempt, and Local Network denial reported as such.
///
/// Wire: frames of `DirectFrame` (kind + length + bytes). Each side's first frame is a `DirectHello` naming its
/// `PeerID`; the client is connected when the host's hello arrives. `.unreliable` sends go over the same TCP
/// connection, but a phone that still has `maxUnreliableInFlight` of them queued skips the new one, so a slow link
/// sheds old real-time snapshots instead of falling behind. No TLS: the games send moves and views, and the card
/// games that hide secrets encrypt them themselves (`MentalPoker`).
///
/// Every callback is delivered on the main queue (`start(queue: .main)`) and handled on the main actor.
@MainActor
@Observable
public final class DirectLinkTransport: NearbyTransport {
    public let localPeer: PeerID
    public let role: NearbyRole
    public private(set) var connectedPeers: [PeerID] = []
    public private(set) var discoveredHosts: [DiscoveredHost] = []
    public private(set) var joinState: NearbyJoinState = .idle
    public private(set) var inviteAttempt = 0
    public private(set) var lastError: String?
    public private(set) var isRunning = false
    /// Host role: whether the game is advertised (`setDiscoverable`).
    public private(set) var isDiscoverable = true
    @ObservationIgnored public var onEvent: ((TransportEvent) -> Void)?
    @ObservationIgnored public var rejoinToken: String?
    @ObservationIgnored public var retryPolicy = InviteRetryPolicy.standard

    /// One TCP connection, from the first byte to its close.
    private final class Link {
        let connection: NWConnection
        /// Set once its hello has arrived (the peer it is to).
        var peer: PeerID?
        var reader = DirectFrameReader()
        var unreliableInFlight = 0
        var isClosed = false
        init(_ connection: NWConnection) { self.connection = connection }
    }

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var browser: NWBrowser?
    /// Client role: where each visible host listens.
    @ObservationIgnored private var endpoints: [PeerID: NWEndpoint] = [:]
    /// Every connection not yet closed, handshaking ones included.
    @ObservationIgnored private var links: [ObjectIdentifier: Link] = [:]
    /// The open link to each connected peer.
    @ObservationIgnored private var linkByPeer: [PeerID: Link] = [:]
    /// Client role: the connection of the join attempt under way.
    @ObservationIgnored private var joining: (host: DiscoveredHost, link: Link)?
    @ObservationIgnored private var attemptTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectTarget: PeerID?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var flushTask: Task<Void, Never>?

    /// Creates a transport. `displayName` is what other phones see.
    public init(displayName: String, role: NearbyRole) {
        localPeer = PeerID.make(displayName: NearbyService.peerDisplayName(displayName))
        self.role = role
    }

    // MARK: - Parameters

    /// TCP with no Nagle delay and fast keep-alive, over peer-to-peer Wi-Fi or the local network, never cellular.
    private static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = DirectLinkService.keepaliveIdle
        tcp.keepaliveInterval = DirectLinkService.keepaliveInterval
        tcp.keepaliveCount = DirectLinkService.keepaliveCount
        tcp.connectionTimeout = DirectLinkService.tcpConnectTimeout
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        parameters.prohibitedInterfaceTypes = [.cellular]
        parameters.serviceClass = .responsiveData
        return parameters
    }

    // MARK: - Lifecycle

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        lastError = nil
        switch role {
        case .host: startListener()
        case .client: startBrowser()
        }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        attemptTask?.cancel()
        retryTask?.cancel()
        reconnectTask?.cancel()
        flushTask?.cancel()
        attemptTask = nil
        retryTask = nil
        reconnectTask = nil
        flushTask = nil
        reconnectTarget = nil
        joining = nil
        inviteAttempt = 0
        for link in links.values {
            link.isClosed = true
            link.connection.cancel()
        }
        links = [:]
        linkByPeer = [:]
        endpoints = [:]
        let gone = connectedPeers
        connectedPeers = []
        discoveredHosts = []
        joinState = .idle
        for peer in gone { onEvent?(.peerDisconnected(peer)) }
    }

    public func stopAfterFlushing() {
        guard isRunning else { return }
        listener?.service = nil
        browser?.cancel()
        browser = nil
        reconnectTarget = nil
        reconnectTask?.cancel()
        guard !connectedPeers.isEmpty else { return stop() }
        for link in linkByPeer.values { write(DirectFrame(.bye), on: link) }
        flushTask?.cancel()
        flushTask = Task { [self] in   // strong: the session may already have let go of this transport
            try? await Task.sleep(for: .seconds(DirectLinkService.flushDelay))
            stop()
        }
    }

    public var canPauseDiscovery: Bool {
        if case .host = role { return true }
        return false
    }

    public func setDiscoverable(_ discoverable: Bool) {
        guard case .host = role, discoverable != isDiscoverable else { return }
        isDiscoverable = discoverable
        NetworkLog.log("direct: advertising \(discoverable ? "on" : "off")")
        guard isRunning else { return }
        listener?.service = discoverable ? advertisedService() : nil
    }

    public func restartDiscovery() {
        guard isRunning else { return }
        switch role {
        case .host:
            lastError = nil
            if let listener, Self.isUsable(listener.state) {
                listener.service = isDiscoverable ? advertisedService() : nil
            } else {
                startListener()
            }
        case .client:
            guard reconnectTarget != nil || connectedPeers.isEmpty else { return }
            lastError = nil
            startBrowser()
            retryReconnect()
        }
    }

    /// A listener that can still advertise (not failed or cancelled).
    private static func isUsable(_ state: NWListener.State) -> Bool {
        switch state {
        case .failed, .cancelled: return false
        default: return true
        }
    }

    // MARK: - Host: listening

    private func advertisedService() -> NWListener.Service? {
        guard case let .host(sessionName) = role else { return nil }
        var txt = NWTXTRecord()
        for (key, value) in DirectAdvert.txt(peer: localPeer, sessionName: sessionName, rejoinToken: rejoinToken) {
            txt[key] = value
        }
        return NWListener.Service(name: DirectAdvert.instanceName(for: localPeer), type: DirectLinkService.bonjourType,
                                  domain: nil, txtRecord: txt)
    }

    private func startListener() {
        listener?.cancel()
        let made: NWListener
        do {
            made = try NWListener(using: Self.parameters())
        } catch {
            NetworkLog.log("direct: listener failed to start: \(error)")
            lastError = "Couldn't start the game for nearby devices. Try again."
            return
        }
        made.service = isDiscoverable ? advertisedService() : nil
        made.stateUpdateHandler = { [weak self, weak made] state in
            MainActor.assumeIsolated {
                guard let self, let made, self.listener === made else { return }
                self.listenerChanged(state)
            }
        }
        made.newConnectionHandler = { [weak self, weak made] connection in
            MainActor.assumeIsolated {
                guard let self, let made, self.listener === made, self.isRunning else { return connection.cancel() }
                self.accept(connection)
            }
        }
        listener = made
        made.start(queue: .main)
    }

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            lastError = nil
            NetworkLog.log("direct: listening on port \(listener?.port?.rawValue ?? 0)")
        case let .waiting(error), let .failed(error):
            NetworkLog.log("direct: listener \(state): \(error)")
            lastError = Self.describe(error)
        default:
            break
        }
    }

    /// A phone connected; it is a player once its hello arrives (`helloTimeout`).
    private func accept(_ connection: NWConnection) {
        let link = Link(connection)
        open(link)
        Task { [weak self, weak link] in
            try? await Task.sleep(for: .seconds(DirectLinkService.helloTimeout))
            guard let self, let link, !link.isClosed, link.peer == nil else { return }
            NetworkLog.log("direct: no hello from a new connection; closing it")
            self.close(link)
        }
    }

    // MARK: - Client: browsing and joining

    private func startBrowser() {
        browser?.cancel()
        let made = NWBrowser(for: .bonjourWithTXTRecord(type: DirectLinkService.bonjourType, domain: nil),
                             using: Self.parameters())
        made.stateUpdateHandler = { [weak self, weak made] state in
            MainActor.assumeIsolated {
                guard let self, let made, self.browser === made else { return }
                switch state {
                case let .waiting(error), let .failed(error):
                    NetworkLog.log("direct: browser \(state): \(error)")
                    self.lastError = Self.describe(error)
                case .ready:
                    self.lastError = nil
                default:
                    break
                }
            }
        }
        made.browseResultsChangedHandler = { [weak self, weak made] results, _ in
            MainActor.assumeIsolated {
                guard let self, let made, self.browser === made else { return }
                self.found(results)
            }
        }
        browser = made
        made.start(queue: .main)
    }

    private func found(_ results: Set<NWBrowser.Result>) {
        var hosts: [DiscoveredHost] = []
        var places: [PeerID: NWEndpoint] = [:]
        for result in results {
            guard case let .bonjour(record) = result.metadata,
                  let host = DirectAdvert.host(txt: record.dictionary, local: localPeer) else { continue }
            if places[host.peer] == nil { hosts.append(host) }
            places[host.peer] = result.endpoint
        }
        // Keep the order hosts were first seen in, so the list doesn't shuffle.
        let old = discoveredHosts.map(\.peer)
        hosts.sort { (old.firstIndex(of: $0.peer) ?? .max, $0.peer) < (old.firstIndex(of: $1.peer) ?? .max, $1.peer) }
        endpoints = places
        if hosts != discoveredHosts { discoveredHosts = hosts }
        if let target = reconnectTarget, places[target] != nil { retryReconnect() }
    }

    public func invite(_ host: DiscoveredHost) {
        guard case .client = role, isRunning, endpoints[host.peer] != nil else {
            joinState = .failed("\(host.sessionName) is no longer nearby")
            return
        }
        if connectedPeers.contains(host.peer) {
            joinState = .connected(host.peer)
            return
        }
        if joinState == .inviting(host.peer) { return }
        retryTask?.cancel()
        inviteAttempt = 1
        joinState = .inviting(host.peer)
        attempt(host)
    }

    /// One join attempt: a fresh connection to the host, our hello, and `attemptTimeout` for its answer.
    private func attempt(_ host: DiscoveredHost) {
        if let old = joining?.link { close(old) }
        guard let endpoint = endpoints[host.peer] else {
            return attemptFailed(host, reason: "\(host.sessionName) is no longer nearby")
        }
        NetworkLog.log("direct: connecting to \(host.peer.rawValue), attempt \(inviteAttempt)")
        let link = Link(NWConnection(to: endpoint, using: Self.parameters()))
        joining = (host, link)
        open(link)
        write(DirectHello(peer: localPeer).frame, on: link)   // queued until the connection is ready
        attemptTask?.cancel()
        attemptTask = Task { [weak self, weak link] in
            try? await Task.sleep(for: .seconds(DirectLinkService.attemptTimeout))
            guard !Task.isCancelled, let self, let link, self.joining?.link === link else { return }
            NetworkLog.log("direct: attempt \(self.inviteAttempt) timed out")
            self.attemptFailed(host, reason: Self.joinFailedMessage(host))
        }
    }

    /// An attempt failed: try again on a new connection after a pause, or report `reason` when out of attempts.
    private func attemptFailed(_ host: DiscoveredHost, reason: String) {
        guard joinState == .inviting(host.peer) else { return }
        attemptTask?.cancel()
        if let link = joining?.link {
            joining = nil
            close(link)
        }
        guard let pause = retryPolicy.delay(afterFailedAttempt: inviteAttempt), isRunning else {
            NetworkLog.log("direct: join failed after \(inviteAttempt) attempt(s)")
            inviteAttempt = 0
            joinState = .failed(reason)
            return
        }
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled, let self, self.isRunning, self.joinState == .inviting(host.peer) else { return }
            self.inviteAttempt += 1
            self.attempt(self.discoveredHosts.first { $0.peer == host.peer } ?? host)
        }
    }

    private static func joinFailedMessage(_ host: DiscoveredHost) -> String {
        "Couldn't join \(host.sessionName). Keep the phones close with Wi-Fi on. They don't need to be on the same Wi-Fi network."
    }

    public func reconnect(to peer: PeerID) {
        guard case .client = role, isRunning, !connectedPeers.contains(peer) else { return }
        reconnectTarget = peer
        if case .failed = joinState { joinState = .idle }
        if browser == nil { startBrowser() }
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.reconnectTarget != nil else { return }
                self.retryReconnect()
                try? await Task.sleep(for: .seconds(DirectLinkService.reconnectPollInterval))
            }
        }
    }

    private func retryReconnect() {
        guard let target = reconnectTarget, isRunning, !connectedPeers.contains(target) else { return }
        if case .inviting = joinState { return }
        guard let host = discoveredHosts.first(where: { $0.peer == target }) else { return }
        invite(host)
    }

    // MARK: - Sending

    public func send(_ data: Data, to peers: [PeerID], mode: SendMode) throws {
        guard isRunning else { throw TransportError.notStarted }
        var targets: [Link] = []
        for peer in peers {
            guard let link = linkByPeer[peer], !link.isClosed else { throw TransportError.notConnected(peer) }
            targets.append(link)
        }
        guard !targets.isEmpty else { return }
        let frame = DirectFrame(.data, data)
        for link in targets {
            if mode == .unreliable {
                // The phone hasn't taken the last few yet: skip this one, a fresher one follows.
                guard link.unreliableInFlight < DirectLinkService.maxUnreliableInFlight else { continue }
                link.unreliableInFlight += 1
                write(frame, on: link) { link.unreliableInFlight -= 1 }
            } else {
                write(frame, on: link)
            }
        }
    }

    private func write(_ frame: DirectFrame, on link: Link, done: (() -> Void)? = nil) {
        guard !link.isClosed else { return }
        link.connection.send(content: frame.encoded, completion: .contentProcessed { [weak self, weak link] error in
            MainActor.assumeIsolated {
                done?()
                guard let error, let self, let link, !link.isClosed else { return }
                NetworkLog.log("direct: send failed to \(link.peer?.rawValue ?? "?"): \(error)")
                self.close(link)
            }
        })
    }

    // MARK: - Links

    /// Starts a connection (accepted or outgoing) and its receive loop.
    private func open(_ link: Link) {
        links[ObjectIdentifier(link)] = link
        link.connection.stateUpdateHandler = { [weak self, weak link] state in
            MainActor.assumeIsolated {
                guard let self, let link, !link.isClosed else { return }
                self.linkChanged(link, state)
            }
        }
        link.connection.start(queue: .main)
        receive(on: link)
    }

    private func linkChanged(_ link: Link, _ state: NWConnection.State) {
        switch state {
        case let .waiting(error):
            // No route right now. A join attempt keeps waiting: peer-to-peer Wi-Fi can take a few seconds to come up
            // with no shared network (issue 75), and failing at once would spend every retry in about three seconds.
            // `attemptTimeout` (and TCP's own connect timeout) end the attempt if no route appears.
            NetworkLog.log("direct: link to \(link.peer?.rawValue ?? "a new phone") waiting: \(error)")
            if joining?.link === link { return }
            if link.peer != nil {
                close(link)
            }
        case let .failed(error):
            NetworkLog.log("direct: link to \(link.peer?.rawValue ?? "a new phone") failed: \(error)")
            close(link)
        case .cancelled:
            close(link)
        default:
            break
        }
    }

    private func receive(on link: Link) {
        link.connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self, weak link] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let link, !link.isClosed else { return }
                if let data, !data.isEmpty {
                    do {
                        for frame in try link.reader.append(data) {
                            self.handle(frame, on: link)
                            if link.isClosed { return }
                        }
                    } catch {
                        NetworkLog.log("direct: unreadable stream from \(link.peer?.rawValue ?? "?"): \(error)")
                        return self.close(link)
                    }
                }
                if isComplete || error != nil { return self.close(link) }
                self.receive(on: link)
            }
        }
    }

    private func handle(_ frame: DirectFrame, on link: Link) {
        switch frame.kind {
        case .hello:
            guard link.peer == nil, let hello = DirectHello(frame) else {
                NetworkLog.log("direct: unexpected hello; closing the link")
                return close(link)
            }
            switch role {
            case .host:
                // A phone joining again replaces its old link: it only dials when it has lost us.
                if let old = linkByPeer[hello.peerID] { close(old) }
                write(DirectHello(peer: localPeer).frame, on: link)
                connected(link, as: hello.peerID)
            case .client:
                guard let join = joining, join.link === link, hello.peerID == join.host.peer else {
                    NetworkLog.log("direct: hello from an unexpected host; closing the link")
                    return close(link)
                }
                joining = nil
                attemptTask?.cancel()
                retryTask?.cancel()
                inviteAttempt = 0
                connected(link, as: hello.peerID)
                joinState = .connected(hello.peerID)
                if reconnectTarget == hello.peerID {
                    reconnectTarget = nil
                    reconnectTask?.cancel()
                }
                // Joined: stop browsing to spare the radio. `reconnect(to:)` starts it again if the link drops.
                browser?.cancel()
                browser = nil
            }
        case .data:
            guard let peer = link.peer, linkByPeer[peer] === link else { return }
            onEvent?(.message(frame.payload, from: peer))
        case .bye:
            close(link)
        }
    }

    private func connected(_ link: Link, as peer: PeerID) {
        link.peer = peer
        linkByPeer[peer] = link
        if !connectedPeers.contains(peer) { connectedPeers.append(peer) }
        NetworkLog.log("direct: connected to \(peer.rawValue) over \(Self.route(link.connection))")
        onEvent?(.peerConnected(peer))
    }

    /// Closes a link once. Its peer is reported gone only if this was its current link.
    private func close(_ link: Link) {
        guard !link.isClosed else { return }
        link.isClosed = true
        link.connection.cancel()
        links[ObjectIdentifier(link)] = nil
        if let join = joining, join.link === link {
            joining = nil
            attemptFailed(join.host, reason: Self.joinFailedMessage(join.host))
        }
        guard let peer = link.peer, linkByPeer[peer] === link else { return }
        linkByPeer[peer] = nil
        connectedPeers.removeAll { $0 == peer }
        if joinState == .connected(peer) { joinState = .idle }
        onEvent?(.peerDisconnected(peer))
    }

    // MARK: - Words for the log and the UI

    /// Which interface a connection uses, for the log ("peer-to-peer Wi-Fi", "Wi-Fi network", ...).
    private static func route(_ connection: NWConnection) -> String {
        guard let path = connection.currentPath else { return "unknown" }
        if let interface = path.availableInterfaces.first(where: { path.usesInterfaceType($0.type) }) {
            if interface.name.hasPrefix("awdl") || interface.name.hasPrefix("llw") { return "peer-to-peer Wi-Fi (\(interface.name))" }
            switch interface.type {
            case .wifi: return "Wi-Fi network (\(interface.name))"
            case .wiredEthernet: return "Ethernet (\(interface.name))"
            case .loopback: return "loopback"
            default: return interface.name
            }
        }
        return "unknown"
    }

    /// What to show for a discovery error. Local Network access denied is the one people can fix.
    private static func describe(_ error: NWError) -> String {
        if case let .dns(code) = error, code == -65570 {   // kDNSServiceErr_PolicyDenied
            return "Couldn't search for nearby devices. Allow Local Network access for KTG in Settings."
        }
        return "Couldn't search for nearby devices. Check that Wi-Fi is on."
    }
}
#endif
