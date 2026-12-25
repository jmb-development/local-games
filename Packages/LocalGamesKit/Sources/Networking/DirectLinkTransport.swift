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
/// sheds old real-time snapshots instead of falling behind.
///
/// Everything after the two hellos is encrypted (`DirectHandshake`, `DirectSecureChannel`), with keys made fresh for
/// each connection. The hellos carry the keys, so it costs no extra round trip and changes nothing about how phones
/// connect.
///
/// When the game moves to another phone (`HostTakeover`), clients find it by its rejoin token (`reconnect(to:game:)`);
/// a host that may have been replaced browses for another one with its token (`watchForRivals`).
///
/// iOS can shut the listener or the browser of an app it suspended. Either one failing is replaced by a new one for
/// as long as the transport runs (`discoveryFailed`), and coming back to the foreground always starts a new listener.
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
    public private(set) var discoveryProblem: DiscoveryProblem?
    public private(set) var isRunning = false
    /// Host role: whether the game is advertised (`setDiscoverable`).
    public private(set) var isDiscoverable = true
    @ObservationIgnored public var onEvent: ((TransportEvent) -> Void)?
    @ObservationIgnored public var rejoinToken: String?
    @ObservationIgnored public var claim: HostClaim? {
        didSet {
            guard claim != oldValue, isRunning, isDiscoverable, hasUsableListener else { return }
            listener?.service = advertisedService()
        }
    }
    @ObservationIgnored public var onRival: ((HostClaim) -> Void)?
    /// Host role: browsing for another host of this game.
    @ObservationIgnored private var isWatchingForRivals = false
    @ObservationIgnored public var retryPolicy = InviteRetryPolicy.standard

    /// One TCP connection, from the first byte to its close.
    private final class Link {
        let connection: NWConnection
        /// Set once its hello has arrived (the peer it is to).
        var peer: PeerID?
        var reader = DirectFrameReader()
        /// Client role: our half of the key exchange, sent in our hello.
        var handshake: DirectHandshake?
        /// Encrypts and decrypts every frame after the hellos; set once both are in.
        var channel: DirectSecureChannel?
        var unreliableInFlight = 0
        var isClosed = false
        init(_ connection: NWConnection) { self.connection = connection }
    }

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var browser: NWBrowser?
    /// Client role: where each visible host listens. Usually one place; for a moment after a host started a new
    /// listener its old one may still be listed too, so each attempt tries the next.
    @ObservationIgnored private var endpoints: [PeerID: [NWEndpoint]] = [:]
    /// Every connection not yet closed, handshaking ones included.
    @ObservationIgnored private var links: [ObjectIdentifier: Link] = [:]
    /// The open link to each connected peer.
    @ObservationIgnored private var linkByPeer: [PeerID: Link] = [:]
    /// Client role: the connection of the join attempt under way.
    @ObservationIgnored private var joining: (host: DiscoveredHost, link: Link)?
    @ObservationIgnored private var attemptTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    /// Every host in sight, also two of the same game.
    @ObservationIgnored private var allHosts: [DiscoveredHost] = []
    /// The current browser has found something: until then the lists are from the one before.
    @ObservationIgnored private var hasLooked = false
    /// How often a host in sight didn't answer.
    @ObservationIgnored private var failures: [HostClaim: Int] = [:]
    /// The lost host, and its game's rejoin token.
    @ObservationIgnored private var reconnectTarget: (peer: PeerID, game: String?)?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    /// The wait before a failed listener or browser is replaced, and how many failed in a row.
    @ObservationIgnored private var restartTask: Task<Void, Never>?
    @ObservationIgnored private var discoveryFailures = 0
    /// When the current listener or browser last said it was running.
    @ObservationIgnored private var readySince: ContinuousClock.Instant?

    /// Creates a transport. `displayName` is what other phones see of a host. A joining phone's name isn't in its
    /// `PeerID`, which its hello sends in the clear; the host learns it from the session's own hello, encrypted.
    public init(displayName: String, role: NearbyRole) {
        switch role {
        case .host: localPeer = PeerID.make(displayName: NearbyService.peerDisplayName(displayName))
        case .client: localPeer = PeerID.make(displayName: NearbyService.peerDisplayName(""), suffixLength: 12)
        }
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
        clearProblem()
        switch role {
        case .host:
            startListener()
            if isWatchingForRivals { startBrowser() }
        case .client: startBrowser()
        }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        isWatchingForRivals = false
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        attemptTask?.cancel()
        retryTask?.cancel()
        reconnectTask?.cancel()
        flushTask?.cancel()
        restartTask?.cancel()
        restartTask = nil
        discoveryFailures = 0
        readySince = nil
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
        allHosts = []
        failures = [:]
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
        restartTask?.cancel()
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
        if discoverable, !hasUsableListener { return startListener() }
        listener?.service = discoverable ? advertisedService() : nil
    }

    public func restartDiscovery() {
        guard isRunning else { return }
        switch role {
        case .host:
            // Always a new listener: one that iOS shut while the app was suspended can still say it is ready.
            // Phones already connected keep their links.
            clearProblem()
            startListener()
            if isWatchingForRivals { startBrowser() }
        case .client:
            guard isLookingForHost else { return }
            clearProblem()
            startBrowser()
            retryReconnect()
        }
    }

    /// True while there is a listener that can still advertise (not failed or cancelled).
    private var hasUsableListener: Bool {
        switch listener?.state {
        case nil, .failed, .cancelled: return false
        default: return true
        }
    }

    /// Client role: not joined, or trying to get back to a lost host.
    private var isLookingForHost: Bool { reconnectTarget != nil || connectedPeers.isEmpty }

    /// The listener or browser is gone for good: makes a new one after `DirectLinkService.discoveryRestartDelay`.
    /// Without this a host whose listener died mid-match could never be found again by a phone that dropped.
    private func discoveryFailed() {
        guard isRunning else { return }
        // One that ran for a while starts the count over; one that says ready and fails at once doesn't.
        if let readySince, ContinuousClock.now - readySince > DirectLinkService.steadyDiscovery { discoveryFailures = 0 }
        readySince = nil
        discoveryFailures += 1
        let pause = DirectLinkService.discoveryRestartDelay(afterFailures: discoveryFailures)
        restartTask?.cancel()
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled, let self, self.isRunning else { return }
            switch self.role {
            case .host: self.startListener()
            case .client: if self.isLookingForHost { self.startBrowser() }
            }
        }
    }

    /// The listener or browser is running.
    private func discoveryReady() {
        if readySince == nil { readySince = .now }
        clearProblem()
    }

    private func clearProblem() {
        lastError = nil
        discoveryProblem = nil
    }

    private func report(_ error: NWError) {
        // kDNSServiceErr_PolicyDenied is the one people can fix in Settings; nothing else is about permission.
        if case let .dns(code) = error, code == -65570 {
            discoveryProblem = .localNetworkDenied
            lastError = "Couldn't search for nearby devices. Allow Local Network access for KTG in Settings."
        } else {
            discoveryProblem = .radio
            lastError = "Couldn't search for nearby devices. Check that Wi-Fi is on."
        }
    }

    // MARK: - Host: listening

    private func advertisedService() -> NWListener.Service? {
        guard case let .host(sessionName) = role else { return nil }
        var txt = NWTXTRecord()
        for (key, value) in DirectAdvert.txt(peer: localPeer, sessionName: sessionName, rejoinToken: rejoinToken,
                                              claim: claim) {
            txt[key] = value
        }
        return NWListener.Service(name: DirectAdvert.instanceName(for: localPeer), type: DirectLinkService.bonjourType,
                                  domain: nil, txtRecord: txt)
    }

    private func startListener() {
        restartTask?.cancel()
        listener?.cancel()
        let made: NWListener
        do {
            made = try NWListener(using: Self.parameters())
        } catch {
            NetworkLog.log("direct: listener failed to start: \(error)")
            listener = nil
            discoveryProblem = .radio
            lastError = "Couldn't start the game for nearby devices. Try again."
            return discoveryFailed()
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
            discoveryReady()
            NetworkLog.log("direct: listening on port \(listener?.port?.rawValue ?? 0)")
        case let .waiting(error):
            NetworkLog.log("direct: listener waiting: \(error)")
            report(error)
        case let .failed(error):
            NetworkLog.log("direct: listener failed; starting a new one: \(error)")
            report(error)
            discoveryFailed()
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

    public func watchForRivals(_ watch: Bool) {
        guard case .host = role, watch || isWatchingForRivals else { return }
        isWatchingForRivals = watch
        guard isRunning else { return }
        if watch {
            startBrowser()
        } else {
            browser?.cancel()
            browser = nil
        }
    }

    private func startBrowser() {
        if case .client = role { restartTask?.cancel() }
        browser?.cancel()
        hasLooked = false
        let made = NWBrowser(for: .bonjourWithTXTRecord(type: DirectLinkService.bonjourType, domain: nil),
                             using: Self.parameters())
        made.stateUpdateHandler = { [weak self, weak made] state in
            MainActor.assumeIsolated {
                guard let self, let made, self.browser === made else { return }
                switch state {
                case _ where self.role != .client:
                    break   // a host's look for rivals: its listener is what matters to people
                case let .waiting(error):
                    NetworkLog.log("direct: browser waiting: \(error)")
                    self.report(error)
                case let .failed(error):
                    NetworkLog.log("direct: browser failed; starting a new one: \(error)")
                    self.report(error)
                    self.discoveryFailed()
                case .ready:
                    self.discoveryReady()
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
        hasLooked = true
        var hosts: [DiscoveredHost] = []
        var places: [PeerID: [NWEndpoint]] = [:]
        for result in results {
            guard case let .bonjour(record) = result.metadata,
                  let host = DirectAdvert.host(txt: record.dictionary, local: localPeer) else { continue }
            if places[host.peer] == nil { hosts.append(host) }
            places[host.peer, default: []].append(result.endpoint)
        }
        if case .host = role {
            for host in hosts where rejoinToken != nil && host.rejoinToken == rejoinToken { onRival?(host.claim) }
            return
        }
        allHosts = hosts
        endpoints = places
        listHosts()
        if reconnectTarget != nil { retryReconnect() }
    }

    /// Updates `discoveredHosts`.
    private func listHosts() {
        var hosts = DiscoveredHost.oncePerGame(allHosts, failures: failures)
        // Keep the order hosts were first seen in, so the list doesn't shuffle.
        let old = discoveredHosts.map(\.peer)
        hosts.sort { (old.firstIndex(of: $0.peer) ?? .max, $0.peer) < (old.firstIndex(of: $1.peer) ?? .max, $1.peer) }
        if hosts != discoveredHosts { discoveredHosts = hosts }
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
        guard let places = endpoints[host.peer], !places.isEmpty else {
            return attemptFailed(host, reason: "\(host.sessionName) is no longer nearby")
        }
        let endpoint = places[max(0, inviteAttempt - 1) % places.count]
        NetworkLog.log("direct: connecting to \(host.peer.rawValue), attempt \(inviteAttempt)")
        let link = Link(NWConnection(to: endpoint, using: Self.parameters()))
        let handshake = DirectHandshake(peer: localPeer)
        link.handshake = handshake
        joining = (host, link)
        open(link)
        write(handshake.hello, on: link)   // queued until the connection is ready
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
        let pause = retryPolicy.delay(afterFailedAttempt: inviteAttempt)
        if reconnectTarget != nil || pause == nil {   // another phone may host the same game: that one next
            failures[host.claim, default: 0] += 1
            listHosts()
        }
        guard let pause, isRunning else {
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

    public func reconnect(to peer: PeerID) { reconnect(to: peer, game: nil) }

    public var followsGame: Bool { role == .client }

    public func sees(game: String?) -> Bool {
        guard let game, hasLooked else { return false }
        return discoveredHosts.contains { $0.rejoinToken == game }
    }

    public func giveUp(on host: PeerID) {
        guard case .client = role, let link = linkByPeer[host] else { return }
        close(link)
    }

    public func reconnect(to peer: PeerID, game: String?) {
        guard case .client = role, isRunning, !connectedPeers.contains(peer) else { return }
        reconnectTarget = (peer, game)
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
        guard let target = reconnectTarget, isRunning, connectedPeers.isEmpty else { return }
        // The same game first, whoever hosts it now (`oncePerGame` left only the host to try next).
        guard let host = discoveredHosts.first(where: { target.game != nil && $0.rejoinToken == target.game })
                ?? discoveredHosts.first(where: { $0.peer == target.peer }) else { return }
        invite(host)   // drops an attempt at the old host's phone if the game has moved on meanwhile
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

    /// Queues `frame`, encrypted unless it is our hello.
    private func write(_ frame: DirectFrame, on link: Link, done: (() -> Void)? = nil) {
        guard !link.isClosed else { return }
        var out = frame
        if frame.kind != .hello {
            guard let sealed = try? link.channel?.seal(frame) else {   // never send anything else in the clear
                NetworkLog.log("direct: couldn't encrypt for \(link.peer?.rawValue ?? "a new phone"); closing the link")
                return close(link)
            }
            out = sealed
        }
        link.connection.send(content: out.encoded, completion: .contentProcessed { [weak self, weak link] error in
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
                let handshake = DirectHandshake(peer: localPeer)
                guard let channel = try? handshake.channel(as: .host, theirs: frame) else {
                    NetworkLog.log("direct: no usable key in a new phone's hello; closing the link")
                    return close(link)
                }
                // A phone joining again replaces its old link: it only dials when it has lost us.
                if let old = linkByPeer[hello.peerID] { close(old) }
                write(handshake.hello, on: link)
                link.channel = channel
                connected(link, as: hello.peerID)
            case .client:
                guard let join = joining, join.link === link, hello.peerID == join.host.peer,
                      let channel = try? link.handshake?.channel(as: .client, theirs: frame) else {
                    NetworkLog.log("direct: hello from an unexpected host; closing the link")
                    return close(link)
                }
                link.channel = channel
                link.handshake = nil
                joining = nil
                attemptTask?.cancel()
                retryTask?.cancel()
                inviteAttempt = 0
                failures = [:]
                connected(link, as: hello.peerID)
                joinState = .connected(hello.peerID)
                reconnectTarget = nil
                reconnectTask?.cancel()
                // Joined: stop browsing to spare the radio. `reconnect(to:)` starts it again if the link drops.
                restartTask?.cancel()
                browser?.cancel()
                browser = nil
            }
        case .data, .bye:
            guard let opened = try? link.channel?.open(frame) else {
                NetworkLog.log("direct: couldn't decrypt from \(link.peer?.rawValue ?? "a new phone"); closing the link")
                return close(link)
            }
            if opened.kind == .bye { return close(link) }
            guard let peer = link.peer, linkByPeer[peer] === link else { return }
            onEvent?(.message(opened.payload, from: peer))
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
}
#endif
