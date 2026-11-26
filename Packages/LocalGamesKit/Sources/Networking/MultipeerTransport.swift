import Foundation
import GameCore

/// Constants for the MultipeerConnectivity service. Available on every platform so the app target and tests
/// can check the Info.plist entries (`NSBonjourServices`, `NSLocalNetworkUsageDescription`).
public enum MultipeerService {
    /// Bonjour service type: 1–15 lowercase ASCII letters, digits and hyphens.
    public static let serviceType = "local-games"
    /// The exact entries the app's Info.plist must list under `NSBonjourServices`.
    public static let bonjourServices = ["_\(serviceType)._tcp", "_\(serviceType)._udp"]
    /// Discovery-info key carrying the host's session name.
    public static let sessionNameKey = "name"
    /// Discovery-info key carrying the hosted game's rejoin token (`HostSession.rejoinToken`), so a phone
    /// rejoining after a relaunch finds the same game although its radio identity (`PeerID`) is new on both sides
    /// of a restart. A random token made fresh for each hosted game, never the host's lasting `PlayerID`: anyone
    /// nearby can read discovery info, and it must not follow a child from one game to the next.
    public static let rejoinTokenKey = "rejoin"
    /// Longest rejoin token advertised; longer ones are left out rather than cut (a cut token never matches).
    public static let maxRejoinTokenBytes = 64
    /// How long a client waits for a host to accept one invitation. Generous: with no Wi-Fi network (a plane, a
    /// car) or a poor one, MultipeerConnectivity first tries the network's addresses, gives up on them, and only then
    /// finishes over peer-to-peer Wi-Fi or Bluetooth, which can take well over ten seconds.
    public static let inviteTimeout: TimeInterval = 20
    /// `stopAfterFlushing()`: how long queued messages get before the session disconnects.
    static let flushDelay: Duration = .milliseconds(400)
    /// `reconnect(to:)`: how often a client checks whether to invite the lost host again.
    static let reconnectPollInterval: Duration = .milliseconds(750)

    /// Longest session name advertised, in UTF-8 bytes. A Bonjour TXT entry (`name=value`) must fit in 255 bytes,
    /// and MultipeerConnectivity rejects discovery info that does not.
    static let maxSessionNameBytes = 200

    /// `string` cut to at most `maxUTF8Bytes` UTF-8 bytes without splitting a character. Limits that MC enforces
    /// (peer display name 63 bytes, TXT entries 255 bytes) count bytes, not `Character`s: one emoji can be 25 bytes.
    static func clamp(_ string: String, maxUTF8Bytes: Int) -> String {
        guard string.utf8.count > maxUTF8Bytes else { return string }
        var out = ""
        var bytes = 0
        for ch in string {
            let n = String(ch).utf8.count
            if bytes + n > maxUTF8Bytes { break }
            out.append(ch)
            bytes += n
        }
        return out
    }
}

/// How a client retries joining a host (`MultipeerTransport.invite`). A first handshake that fails is common
/// without a shared Wi-Fi network (issue 75: two phones side by side on a plane saw each other's games but every join
/// was "rejected"), and a second one on a fresh radio session usually gets through. Pure, so the numbers are
/// tested off the phone.
public struct InviteRetryPolicy: Hashable, Sendable {
    /// Invitations sent in all before the join is reported failed.
    public var maxAttempts: Int
    /// Pause before the second invitation; each later one waits this much longer again.
    public var backoff: TimeInterval

    public init(maxAttempts: Int = 3, backoff: TimeInterval = 0.75) {
        self.maxAttempts = max(1, maxAttempts)
        self.backoff = max(0, backoff)
    }

    public static let standard = InviteRetryPolicy()

    /// After `attempt` (1-based) failed: the pause before trying again, or nil to give up.
    public func delay(afterFailedAttempt attempt: Int) -> TimeInterval? {
        guard attempt >= 1, attempt < maxAttempts else { return nil }
        return backoff * Double(attempt)
    }
}

/// A host seen while browsing.
public struct DiscoveredHost: Identifiable, Hashable, Sendable {
    /// The host's peer.
    public let peer: PeerID
    /// The session name the host advertises.
    public let sessionName: String
    /// The hosted game's rejoin token, if the host advertises it (`MultipeerService.rejoinTokenKey`).
    public let rejoinToken: String?
    /// Identity for lists.
    public var id: PeerID { peer }

    /// Creates a discovered host.
    public init(peer: PeerID, sessionName: String, rejoinToken: String? = nil) {
        self.peer = peer
        self.sessionName = sessionName
        self.rejoinToken = rejoinToken
    }
}

#if canImport(MultipeerConnectivity)
import MultipeerConnectivity
import Observation

/// The v1 transport: MultipeerConnectivity over Wi-Fi and Bluetooth with zero setup.
///
/// - Host role: advertises `MultipeerService.serviceType` with the session name and auto-accepts invitations.
///   The session stops advertising during a match where nobody is missing (`setDiscoverable`) and starts again
///   the moment anyone drops, so a dropped phone finds the host again.
/// - Client role: browses, publishes `discoveredHosts`, and joins with `invite(_:)` (15 s timeout).
///
/// One `MCSession` per transport (encryption required). The local `MCPeerID` display name is the
/// `PeerID` itself (`name#suffix`), so both sides derive the same `PeerID` and two phones with the same name
/// never collide. Delegate callbacks are marshalled onto the main actor in arrival order; duplicate
/// connection/disconnection reports for the same peer are collapsed. Call `stop()` when done.
@MainActor
@Observable
public final class MultipeerTransport: Transport {
    /// Which side of the session this device is.
    public enum Role: Hashable, Sendable {
        /// Advertise a session with this name.
        case host(sessionName: String)
        /// Browse for hosts.
        case client
    }

    /// Progress of a client's join attempt.
    public enum JoinState: Hashable, Sendable {
        /// Not trying to join.
        case idle
        /// Invitation sent, waiting for the host.
        case inviting(PeerID)
        /// Connected to this host.
        case connected(PeerID)
        /// The attempt failed; the message is suitable for the UI.
        case failed(String)
    }

    /// This device's peer.
    public let localPeer: PeerID
    /// Host or client.
    public let role: Role
    /// Connected peers, in connection order.
    public private(set) var connectedPeers: [PeerID] = []
    /// Hosts currently visible (client role).
    public private(set) var discoveredHosts: [DiscoveredHost] = []
    /// Join progress (client role).
    public private(set) var joinState: JoinState = .idle
    /// Client role: which invitation of the current join this is (1 = the first; more means a retry is under way,
    /// see `InviteRetryPolicy`). 0 when not joining.
    public private(set) var inviteAttempt = 0
    /// Client role: how failed invitations are retried.
    @ObservationIgnored public var retryPolicy = InviteRetryPolicy.standard
    /// Last discovery/connection problem, for the UI (e.g. local network permission denied).
    public private(set) var lastError: String?
    /// True between `start()` and `stop()`.
    public private(set) var isRunning = false
    /// Event sink, called on the main actor.
    @ObservationIgnored public var onEvent: ((TransportEvent) -> Void)?
    /// Host role: the game's rejoin token (`HostSession.rejoinToken`), advertised so a relaunched phone can find
    /// this game again. Set before `start()`.
    @ObservationIgnored public var rejoinToken: String?
    /// Host role: whether this game is advertised (`setDiscoverable`). True from `start()` until the session says
    /// nobody is missing from a running match.
    public private(set) var isDiscoverable = true

    @ObservationIgnored private let mcPeer: MCPeerID
    /// The radio session. A client that is connected to nobody gets a fresh one before re-inviting a host
    /// (`freshClientSession`): a session whose handshake failed can stay wedged and fail every later one.
    @ObservationIgnored private var session: MCSession
    @ObservationIgnored private let proxy = MultipeerDelegateProxy()
    /// Host role: the advertiser, started and stopped only through this (see `DiscoverySwitch`).
    @ObservationIgnored private var advertising: DiscoverySwitch<MCNearbyServiceAdvertiser>?
    /// Client role: the browser, started and stopped only through this (see `DiscoverySwitch`).
    @ObservationIgnored private var browsing: DiscoverySwitch<MCNearbyServiceBrowser>?
    @ObservationIgnored private let discoveryClock = LiveBotClock()
    @ObservationIgnored private var knownPeers: [PeerID: MCPeerID] = [:]
    @ObservationIgnored private var inviteTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private var inviteRetryTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectTarget: PeerID?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var flushTask: Task<Void, Never>?

    /// Creates a transport. `displayName` is what other phones see (trimmed to fit MultipeerConnectivity's limit).
    public init(displayName: String, role: Role) {
        let peer = PeerID.make(displayName: Self.clampedName(displayName))
        self.localPeer = peer
        self.role = role
        let mc = MCPeerID(displayName: peer.rawValue)
        self.mcPeer = mc
        self.session = Self.makeSession(peer: mc)
        proxy.owner = self
        session.delegate = proxy
        installDiscoverySwitches()
    }

    /// A radio session. Encryption is `.optional`, not `.required`: the extra encrypted handshake is what most
    /// often fails on a slow link or with no Wi-Fi network, and it adds nothing the games need (moves and views; the
    /// card games that hide secrets encrypt them themselves, `MentalPoker`). `.optional` still connects to a phone on
    /// an older build that requires encryption (and then encrypts).
    private static func makeSession(peer: MCPeerID) -> MCSession {
        MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .optional)
    }

    /// Whether a delegate callback came from the session in use (not one replaced by `freshClientSession`).
    fileprivate func isCurrent(_ s: MCSession) -> Bool { s === session }

    /// Client role, connected to nobody: replaces the radio session with a fresh one before a retry. The old one is
    /// disconnected, cut off from the delegate and kept alive a few seconds while MultipeerConnectivity cleans up.
    private func freshClientSession() {
        guard case .client = role, connectedPeers.isEmpty else { return }
        let old = session
        old.delegate = nil
        old.disconnect()
        MultipeerRetirement.keep(old)
        session = Self.makeSession(peer: mcPeer)
        session.delegate = proxy
        NetworkLog.log("multipeer: fresh session for a retry")
    }

    /// Fresh discovery switches for the role (at creation, and after `stop()` retired the old ones). Every stopped or
    /// replaced MultipeerConnectivity object goes to `MultipeerRetirement`, never straight to deallocation.
    private func installDiscoverySwitches() {
        let mc = mcPeer
        let proxy = proxy
        switch role {
        case let .host(sessionName):
            advertising = DiscoverySwitch(clock: discoveryClock, hooks: .init(
                make: { [weak self] in
                    Self.makeAdvertiser(peer: mc, proxy: proxy, sessionName: sessionName, rejoinToken: self?.rejoinToken)
                },
                start: { $0.startAdvertisingPeer() },
                stop: { $0.stopAdvertisingPeer() },
                keep: { old in
                    old.delegate = nil
                    MultipeerRetirement.keep(old)
                }))
        case .client:
            browsing = DiscoverySwitch(clock: discoveryClock, hooks: .init(
                make: {
                    let b = MCNearbyServiceBrowser(peer: mc, serviceType: MultipeerService.serviceType)
                    b.delegate = proxy
                    return b
                },
                start: { $0.startBrowsingForPeers() },
                stop: { $0.stopBrowsingForPeers() },
                keep: { old in
                    old.delegate = nil
                    MultipeerRetirement.keep(old)
                }))
        }
    }

    /// MCPeerID display names must be 1...63 UTF-8 bytes (MC throws otherwise); leave room for the 5-byte `#suffix`.
    private static func clampedName(_ name: String) -> String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines).filter { $0 != "#" }
        let out = MultipeerService.clamp(cleaned, maxUTF8Bytes: 58)
        return out.isEmpty ? "Player" : out
    }

    /// Starts advertising (host) or browsing (client). Idempotent.
    public func start() {
        guard !isRunning else { return }
        isRunning = true
        lastError = nil
        switch role {
        case .host:
            if isDiscoverable { advertising?.turnOn() }
        case .client:
            browsing?.turnOn()
        }
    }

    /// True for the host role, which advertises.
    public var canPauseDiscovery: Bool {
        if case .host = role { return true }
        return false
    }

    /// Host role: stops advertising (a full match with nobody missing) or starts it again (someone dropped, back in
    /// the lobby). Connected phones stay connected either way. The same advertiser is stopped and started
    /// (`DiscoverySwitch`: never twice, and not again within half a second of a stop).
    public func setDiscoverable(_ discoverable: Bool) {
        guard case .host = role, discoverable != isDiscoverable else { return }
        isDiscoverable = discoverable
        NetworkLog.log("multipeer: advertising \(discoverable ? "on" : "off")")
        guard isRunning else { return }
        if discoverable { advertising?.turnOn() } else { advertising?.turnOff() }
    }

    private static func makeAdvertiser(peer mcPeer: MCPeerID, proxy: MultipeerDelegateProxy, sessionName: String,
                                       rejoinToken: String?) -> MCNearbyServiceAdvertiser {
        // Bonjour TXT entries are limited to 255 bytes; count bytes, not Characters (emoji are up to 25+).
        var info = [MultipeerService.sessionNameKey:
                        MultipeerService.clamp(sessionName, maxUTF8Bytes: MultipeerService.maxSessionNameBytes)]
        // Sent whole or not at all: a cut-off token would never match. Tokens are short, far inside a TXT entry.
        if let rejoinToken, rejoinToken.utf8.count <= MultipeerService.maxRejoinTokenBytes {
            info[MultipeerService.rejoinTokenKey] = rejoinToken
        }
        let adv = MCNearbyServiceAdvertiser(peer: mcPeer, discoveryInfo: info, serviceType: MultipeerService.serviceType)
        adv.delegate = proxy
        return adv
    }

    /// Back from the background, where iOS may have stopped the advertiser or browser of a suspended app: starts a
    /// fresh one. Links that are still up are untouched. A host advertises again unless it is quiet on purpose
    /// (`setDiscoverable(false)`: a running match with nobody missing; its players look for it
    /// by its unchanged `PeerID`); a client browses again only while it has no host or is getting back to one, and
    /// a reconnecting client re-invites its host as soon as it shows up.
    public func restartDiscovery() {
        guard isRunning else { return }
        switch role {
        case .host:
            lastError = nil   // a fresh try (e.g. back from turning Local Network on in Settings)
            // A fresh advertiser; it starts only if wanted (a full match with nobody missing stays quiet, and the
            // session turns it back on when someone drops).
            advertising?.restart()
        case .client:
            guard reconnectTarget != nil || connectedPeers.isEmpty else { return }
            lastError = nil
            browsing?.restart()
            browsing?.turnOn()
            retryReconnect()
        }
    }

    /// Stops discovery and disconnects from everyone, reporting each peer as disconnected. Idempotent.
    public func stop() {
        guard isRunning else { return }
        isRunning = false
        // Stopped once and kept alive while MultipeerConnectivity cleans up (`DiscoverySwitch`), even if this
        // transport is released right after.
        advertising?.retire()
        browsing?.retire()
        installDiscoverySwitches()   // in case this transport is started again
        inviteTimeoutTask?.cancel()
        inviteTimeoutTask = nil
        inviteRetryTask?.cancel()
        inviteRetryTask = nil
        inviteAttempt = 0
        reconnectTarget = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        flushTask?.cancel()
        flushTask = nil
        session.disconnect()
        let gone = connectedPeers
        connectedPeers = []
        discoveredHosts = []
        joinState = .idle
        for peer in gone { onEvent?(.peerDisconnected(peer)) }
    }

    /// Stops discovery now and disconnects a moment later, so a goodbye (`kicked`) queued just before still
    /// reaches the other phones. `MCSession.send` only queues; an immediate `disconnect()` usually drops it.
    public func stopAfterFlushing() {
        guard isRunning else { return }
        advertising?.turnOff()   // `stop()` later retires them without stopping them a second time
        browsing?.turnOff()
        reconnectTarget = nil
        reconnectTask?.cancel()
        guard !connectedPeers.isEmpty else { return stop() }
        flushTask?.cancel()
        flushTask = Task { [self] in   // strong: the session may already have let go of this transport
            try? await Task.sleep(for: MultipeerService.flushDelay)
            stop()
        }
    }

    /// Client role: browses again and keeps re-inviting `peer` (the host) until it is connected or `stop()`.
    /// The host advertises again as soon as it notices a player is missing (`HostSession.wantsDiscoverable`) and its
    /// `PeerID` never changes, so it is found by identity.
    public func reconnect(to peer: PeerID) {
        guard case .client = role, isRunning, !connectedPeers.contains(peer) else { return }
        reconnectTarget = peer
        if case .failed = joinState { joinState = .idle }
        browsing?.turnOn()   // the same browser, started only if it isn't already
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.reconnectTarget != nil else { return }
                self.retryReconnect()
                try? await Task.sleep(for: MultipeerService.reconnectPollInterval)
            }
        }
    }

    /// Re-invites the reconnect target when it is visible and no invitation is pending.
    private func retryReconnect() {
        guard let target = reconnectTarget, isRunning, !connectedPeers.contains(target) else { return }
        if case .inviting = joinState { return }
        guard let host = discoveredHosts.first(where: { $0.peer == target }) else { return }
        invite(host)
    }

    /// Sends to connected peers. `.reliable` maps to `MCSessionSendDataMode.reliable`, `.unreliable` to `.unreliable`.
    public func send(_ data: Data, to peers: [PeerID], mode: SendMode) throws {
        guard isRunning else { throw TransportError.notStarted }
        var targets: [MCPeerID] = []
        for peer in peers {
            guard connectedPeers.contains(peer), let mc = knownPeers[peer] else { throw TransportError.notConnected(peer) }
            targets.append(mc)
        }
        guard !targets.isEmpty else { return }
        do {
            try session.send(data, toPeers: targets, with: mode == .reliable ? .reliable : .unreliable)
        } catch {
            throw TransportError.sendFailed(error.localizedDescription)
        }
    }

    /// Client role: asks `host` to let us in. Watch `joinState`; on success `.peerConnected(host.peer)` fires.
    /// A failed or unanswered invitation is retried by itself (`retryPolicy`, on a fresh radio session) while
    /// `joinState` stays `.inviting`; only the last failure is reported.
    public func invite(_ host: DiscoveredHost) {
        guard case .client = role, isRunning, browsing?.currentObject() != nil, knownPeers[host.peer] != nil else {
            joinState = .failed("\(host.sessionName) is no longer nearby")
            return
        }
        if connectedPeers.contains(host.peer) {
            joinState = .connected(host.peer)
            return
        }
        // A second tap while the first invitation is pending would make MC run two handshakes for one peer.
        if joinState == .inviting(host.peer) { return }
        inviteRetryTask?.cancel()
        inviteAttempt = 1
        joinState = .inviting(host.peer)
        sendInvitation(to: host)
    }

    /// Sends one invitation for the join under way and arms its timeout.
    private func sendInvitation(to host: DiscoveredHost) {
        guard let browser = browsing?.currentObject(), let mc = knownPeers[host.peer] else {
            return inviteFailed(host, reason: "\(host.sessionName) is no longer nearby")
        }
        NetworkLog.log("multipeer: inviting \(host.peer.rawValue), attempt \(inviteAttempt)")
        browser.invitePeer(mc, to: session, withContext: nil, timeout: MultipeerService.inviteTimeout)
        inviteTimeoutTask?.cancel()
        let attempt = inviteAttempt
        inviteTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(MultipeerService.inviteTimeout + 1))
            guard !Task.isCancelled, let self, self.joinState == .inviting(host.peer), self.inviteAttempt == attempt else { return }
            self.inviteFailed(host, reason: Self.joinFailedMessage(host))
        }
    }

    /// One invitation failed (declined, dropped mid-handshake or timed out): tries again on a fresh radio session
    /// after a short pause, or reports `reason` once the attempts are used up.
    private func inviteFailed(_ host: DiscoveredHost, reason: String) {
        guard joinState == .inviting(host.peer) else { return }
        inviteTimeoutTask?.cancel()
        guard let pause = retryPolicy.delay(afterFailedAttempt: inviteAttempt), isRunning else {
            NetworkLog.log("multipeer: join failed after \(inviteAttempt) attempt(s)")
            inviteAttempt = 0
            joinState = .failed(reason)
            return
        }
        NetworkLog.log("multipeer: attempt \(inviteAttempt) failed, retrying in \(pause) s")
        inviteRetryTask?.cancel()
        inviteRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled, let self, self.isRunning, self.joinState == .inviting(host.peer) else { return }
            self.freshClientSession()
            self.inviteAttempt += 1
            // The newest advertisement for this host, if it changed while we waited.
            let current = self.discoveredHosts.first { $0.peer == host.peer } ?? host
            self.sendInvitation(to: current)
        }
    }

    private static func joinFailedMessage(_ host: DiscoveredHost) -> String {
        "Couldn't join \(host.sessionName). Keep the phones close with Wi-Fi and Bluetooth on. They don't need to be on the same Wi-Fi network."
    }

    // MARK: - Delegate events (already on the main actor)

    fileprivate func peer(_ mc: MCPeerID, didChange state: MCSessionState) {
        let id = PeerID(mc.displayName)
        switch state {
        case .connected:
            knownPeers[id] = mc
            guard isRunning, !connectedPeers.contains(id) else { return }   // duplicate report
            connectedPeers.append(id)
            if reconnectTarget == id {
                reconnectTarget = nil
                reconnectTask?.cancel()
                reconnectTask = nil
            }
            if joinState == .inviting(id) {
                joinState = .connected(id)
                inviteAttempt = 0
                inviteTimeoutTask?.cancel()
                inviteRetryTask?.cancel()
                browsing?.turnOff()   // joined: save radio and battery
            }
            onEvent?(.peerConnected(id))
        case .notConnected:
            // A stale MCPeerID (same name, earlier connection) must not tear down the current one.
            if let current = knownPeers[id], current != mc { return }
            if joinState == .inviting(id) {
                let host = discoveredHosts.first { $0.peer == id } ?? DiscoveredHost(peer: id, sessionName: id.displayName)
                inviteFailed(host, reason: Self.joinFailedMessage(host))
            }
            guard let index = connectedPeers.firstIndex(of: id) else { return }
            connectedPeers.remove(at: index)
            if joinState == .connected(id) { joinState = .idle }
            onEvent?(.peerDisconnected(id))
        case .connecting:
            break
        @unknown default:
            break
        }
    }

    fileprivate func received(_ data: Data, from mc: MCPeerID) {
        guard isRunning else { return }   // callbacks queued before `stop()` must not reach the session
        let id = PeerID(mc.displayName)
        if !connectedPeers.contains(id) {
            // Data can race ahead of the state callback; trust the session's own view.
            guard session.connectedPeers.contains(mc) else { return }
            peer(mc, didChange: .connected)
        }
        onEvent?(.message(data, from: id))
    }

    fileprivate func invitation(from mc: MCPeerID, handler: @escaping (Bool, MCSession?) -> Void) {
        let id = PeerID(mc.displayName)
        guard isRunning, case .host = role else { return handler(false, nil) }
        // Both sides may try to connect; keep the existing connection and ignore the duplicate.
        if connectedPeers.contains(id) || session.connectedPeers.contains(mc) { return handler(false, nil) }
        knownPeers[id] = mc
        handler(true, session)
    }

    fileprivate func found(_ mc: MCPeerID, info: [String: String]?) {
        guard case .client = role, isRunning, mc != mcPeer else { return }
        let id = PeerID(mc.displayName)
        knownPeers[id] = mc
        let host = DiscoveredHost(peer: id, sessionName: info?[MultipeerService.sessionNameKey] ?? id.displayName,
                                  rejoinToken: info?[MultipeerService.rejoinTokenKey])
        if let i = discoveredHosts.firstIndex(where: { $0.peer == id }) {
            discoveredHosts[i] = host
        } else {
            discoveredHosts.append(host)
        }
        if reconnectTarget == id { retryReconnect() }   // the lost host is back in range: invite right away
    }

    fileprivate func lost(_ mc: MCPeerID) {
        let id = PeerID(mc.displayName)
        discoveredHosts.removeAll { $0.peer == id }
    }

    fileprivate func discoveryFailed(_ error: Error) {
        NetworkLog.log("multipeer: discovery failed: \(error)")
        lastError = "Couldn't search for nearby devices. Allow Local Network access for KTG in Settings."
    }
}

/// Holds stopped MultipeerConnectivity browsers and advertisers for a few seconds before they are released.
/// Stopping one schedules Bonjour clean-up on the main run loop; releasing the object before that runs crashed the
/// app in CFNetwork (`_BrowserCancel`). See `DiscoverySwitch`.
@MainActor
enum MultipeerRetirement {
    /// Long enough for the clean-up queued by a stop to run many times over.
    static let holdSeconds: TimeInterval = 3

    static func keep(_ object: AnyObject) {
        let box = MainQueueBox(value: object)
        DispatchQueue.main.asyncAfter(deadline: .now() + holdSeconds) { withExtendedLifetime(box) {} }
    }
}

/// Lets a value cross to the main queue; only ever touched there.
private struct MainQueueBox<T>: @unchecked Sendable {
    let value: T
}

/// NSObject delegate for MC callbacks, which arrive on arbitrary queues. Hops each one onto the main queue
/// (FIFO, so ordering is preserved) and forwards it to the transport.
private final class MultipeerDelegateProxy: NSObject, MCSessionDelegate, MCNearbyServiceAdvertiserDelegate,
                                            MCNearbyServiceBrowserDelegate, @unchecked Sendable {
    weak var owner: MultipeerTransport?

    private func onMain(_ work: @escaping @MainActor (MultipeerTransport) -> Void) {
        let box = MainQueueBox(value: work)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let owner = self?.owner else { return }
                box.value(owner)
            }
        }
    }

    // MCSessionDelegate
    // Callbacks from a session the transport has replaced (`freshClientSession`) are dropped: a late
    // "not connected" from the old handshake must not fail the retry on the new one.
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let box = MainQueueBox(value: session)
        onMain { owner in
            guard owner.isCurrent(box.value) else { return }
            owner.peer(peerID, didChange: state)
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        let box = MainQueueBox(value: session)
        onMain { owner in
            guard owner.isCurrent(box.value) else { return }
            owner.received(data, from: peerID)
        }
    }

    /// Accepts the other phone's certificate. Without this delegate method some iOS versions stall the handshake
    /// until it times out; there is no identity to check (no `securityIdentity` is used).
    func session(_ session: MCSession, didReceiveCertificate certificate: [Any]?, fromPeer peerID: MCPeerID,
                 certificateHandler: @escaping (Bool) -> Void) {
        certificateHandler(true)
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}

    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, with progress: Progress) {}

    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}

    // MCNearbyServiceAdvertiserDelegate
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        onMain { $0.invitation(from: peerID, handler: invitationHandler) }
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        onMain { $0.discoveryFailed(error) }
    }

    // MCNearbyServiceBrowserDelegate
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        onMain { $0.found(peerID, info: info) }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        onMain { $0.lost(peerID) }
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        onMain { $0.discoveryFailed(error) }
    }
}
#endif
