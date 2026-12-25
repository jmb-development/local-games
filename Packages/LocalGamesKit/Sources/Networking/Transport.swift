import Foundation
import GameCore

/// Which channel a message travels on.
public enum SendMode: String, Hashable, Codable, Sendable {
    /// Ordered, guaranteed delivery (lobby, actions, turn-based views).
    case reliable
    /// Lower latency, may be dropped or reordered (real-time snapshots). Receivers must tolerate gaps.
    case unreliable
}

/// Something that happened on a transport. Always delivered on the main actor.
public enum TransportEvent: Hashable, Sendable {
    /// A remote peer finished connecting.
    case peerConnected(PeerID)
    /// A remote peer went away (left, crashed, out of range, or was disconnected).
    case peerDisconnected(PeerID)
    /// A message arrived from a connected peer.
    case message(Data, from: PeerID)
}

/// Errors thrown by `Transport.send`.
public enum TransportError: Error, Hashable, Sendable, CustomStringConvertible {
    /// The transport has not been started, or was stopped.
    case notStarted
    /// The destination is not (or no longer) connected.
    case notConnected(PeerID)
    /// The underlying framework refused the send.
    case sendFailed(String)

    /// A human-readable description.
    public var description: String {
        switch self {
        case .notStarted: return "The connection is not running"
        case let .notConnected(p): return "\(p.displayName) is not connected"
        case let .sendFailed(reason): return "Could not send: \(reason)"
        }
    }
}

/// A peer-to-peer message pipe. The session layer (`HostSession` / `ClientSession`) is written only against
/// this protocol: nearby play runs on `DirectLinkTransport` (Network.framework; MultipeerConnectivity until 1.1),
/// FaceTime on `SharePlayTransport`, tests on `InMemoryNetwork`.
///
/// Contract:
/// - Every `onEvent` callback is invoked on the main actor, in the order events happened.
/// - `.reliable` messages between two peers arrive in send order; `.unreliable` ones may be lost or reordered.
/// - A transport may deliver events synchronously from inside `send`/`start` (the in-memory transport does),
///   so receivers must tolerate re-entrancy.
@MainActor
public protocol Transport: AnyObject {
    /// This device's identity on the transport.
    var localPeer: PeerID { get }
    /// Peers currently connected to this device.
    var connectedPeers: [PeerID] { get }
    /// Event sink. Set it before calling `start()`.
    var onEvent: ((TransportEvent) -> Void)? { get set }
    /// Sends `data` to each of `peers`. Throws `TransportError` if a peer is not connected.
    func send(_ data: Data, to peers: [PeerID], mode: SendMode) throws
    /// Sends `data` to every connected peer. Failures are logged, not thrown.
    func broadcast(_ data: Data, mode: SendMode)
    /// Starts advertising/browsing/accepting connections. Idempotent.
    func start()
    /// Disconnects from everyone and stops discovery. Idempotent.
    func stop()
    /// Like `stop()`, but gives messages already sent a moment to leave the radio first (a goodbye sent right
    /// before a disconnect is otherwise often lost). Discovery stops at once. Default: `stop()`.
    func stopAfterFlushing()
    /// Client role: the link to `peer` dropped; try to connect to it again (browse and re-invite) until it
    /// comes back (`.peerConnected`) or the transport stops. Default: nothing (the caller waits for a link).
    func reconnect(to peer: PeerID)
    /// The app is back from the background, where iOS may have stopped discovery: advertise (host) or browse
    /// (client) again. Links that survived are kept. Default: nothing.
    func restartDiscovery()
    /// Host role: whether a phone looking for games can find this one (advertising). The host turns it off during
    /// a match where nobody is missing, because advertising costs peer-to-peer Wi-Fi airtime, and back on as soon
    /// as anyone drops. It does not touch links already up. Default: nothing (nothing to advertise).
    func setDiscoverable(_ discoverable: Bool)
    /// True when `setDiscoverable` does something (a radio that advertises). Only then does a host go quiet during a
    /// match and ping its players to notice a dead link. Default: false (FaceTime, solo, wrappers).
    var canPauseDiscovery: Bool { get }
    /// Last discovery problem worth showing (e.g. Local Network access denied); `nil` when fine. Default: `nil`.
    var lastError: String? { get }
    /// What kind of problem `lastError` is, so only a real denial is ever shown as one. Default: `nil`.
    var discoveryProblem: DiscoveryProblem? { get }

    // Passing the host on (`HostTakeover`). A transport that can't leaves all of this at its defaults.

    /// Client role: true when `reconnect(to:game:)` can find the game under a new host. A peer that connects while a
    /// client is reconnecting is then the game's host. Default: false.
    var followsGame: Bool { get }
    /// Like `reconnect(to:)`, but any phone hosting the game with rejoin token `game` will do, the highest claim first
    /// (`game` is `nil` where the transport knows the game itself: FaceTime). Default: `reconnect(to:)`.
    func reconnect(to peer: PeerID, game: String?)
    /// Client role: whether some phone is seen hosting the game right now. Default: false.
    func sees(game: String?) -> Bool
    /// Client role: the host is away and someone else is taking over: drops the link to it, so its
    /// `.peerDisconnected` follows. Default: nothing.
    func giveUp(on host: PeerID)
    /// Host role: this phone's claim to the game, advertised with it. Set before `start()` and whenever it changes.
    var claim: HostClaim? { get set }
    /// Host role: called when another phone is found hosting the same game.
    var onRival: ((HostClaim) -> Void)? { get set }
    /// Host role: actively looks for such phones (asked again, it looks afresh), or stops looking. Default: nothing.
    func watchForRivals(_ watch: Bool)
    /// Host role: this phone is about to stop hosting, but the game goes on: `stop()` must not end it for the others.
    /// Default: nothing.
    func keepGameGoing()
}

/// Why a radio can't advertise or look for games right now.
public enum DiscoveryProblem: Hashable, Sendable {
    /// iOS says this app may not use the Local Network: someone has to allow it in Settings.
    case localNetworkDenied
    /// Anything else, such as Wi-Fi being off or iOS having stopped the radio. It says nothing about permission.
    case radio
}

/// Times the sessions' longer waits: how long a dropped player's seat is held (`HostSession.reconnectGrace`) and
/// how long a client looks for a lost host (`ClientSession.reconnectGrace`). The same clock bots think on:
/// `LiveBotClock` in the app, `ManualBotClock` in tests to skip ahead a minute and a half without waiting.
public typealias SessionClock = BotClock

public extension Transport {
    /// Default: stops at once (in-memory delivery is synchronous, so nothing is waiting to flush).
    func stopAfterFlushing() { stop() }
    /// Default: does nothing; links come back by other means (e.g. `InMemoryNetwork.connect`).
    func reconnect(to peer: PeerID) {}
    /// Default: does nothing (nothing to rediscover).
    func restartDiscovery() {}
    /// Default: does nothing (nothing advertises).
    func setDiscoverable(_ discoverable: Bool) {}
    /// Default: false.
    var canPauseDiscovery: Bool { false }
    /// Default: never reports a problem.
    var lastError: String? { nil }
    /// Default: never reports a problem.
    var discoveryProblem: DiscoveryProblem? { nil }
    var followsGame: Bool { false }
    func reconnect(to peer: PeerID, game: String?) { reconnect(to: peer) }
    func sees(game: String?) -> Bool { false }
    func giveUp(on host: PeerID) {}
    var claim: HostClaim? { get { nil } set {} }
    var onRival: ((HostClaim) -> Void)? { get { nil } set {} }
    func watchForRivals(_ watch: Bool) {}
    func keepGameGoing() {}

    /// Default broadcast: `send` to `connectedPeers`, logging failures.
    func broadcast(_ data: Data, mode: SendMode) {
        let peers = connectedPeers
        guard !peers.isEmpty else { return }
        do { try send(data, to: peers, mode: mode) } catch {
            NetworkLog.log("broadcast failed: \(error)")
        }
    }
}
