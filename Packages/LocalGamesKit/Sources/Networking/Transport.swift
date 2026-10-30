import Foundation

/// Delivery guarantee requested for a send.
public enum SendMode: Sendable, Hashable {
    /// Ordered, guaranteed delivery (lobby, actions, effects, most views).
    case reliable
    /// Lower latency, may drop (and over real radios may reorder). Used for real-time view snapshots.
    case unreliable
}

/// Something that happened on a transport. Always delivered on the main actor.
public enum TransportEvent: Sendable, Equatable {
    /// A peer finished connecting and can now be sent to.
    case peerConnected(PeerID)
    /// A peer disconnected (or was lost). It can no longer be sent to.
    case peerDisconnected(PeerID)
    /// A message arrived from a connected peer.
    case message(Data, from: PeerID)
}

/// Errors thrown by `Transport.send`.
public enum TransportError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The destination is not (or no longer) connected. Nothing was sent.
    case notConnected(PeerID)
    /// The transport has been stopped (or never started).
    case stopped
    /// The underlying radio stack refused the send.
    case sendFailed(String)

    /// Human-readable description.
    public var description: String {
        switch self {
        case let .notConnected(p): return "Peer \(p) is not connected"
        case .stopped: return "The connection has been closed"
        case let .sendFailed(m): return "Send failed: \(m)"
        }
    }
}

/// A peer-to-peer message pipe. Implemented by `InMemoryTransport` (tests, solo play) and
/// `MultipeerTransport` (iOS). Sessions (`HostSession`, `ClientSession`) are written only against this protocol.
///
/// Contract:
/// - `onEvent` is always invoked on the main actor, in the order events happened.
/// - `start()` is idempotent. `stop()` disconnects from every peer and does **not** emit `peerDisconnected`
///   for this side (the caller asked for it); remote peers do get `peerDisconnected`.
/// - `send` throws `TransportError.notConnected` if any destination is not connected (and then sends nothing).
@MainActor
public protocol Transport: AnyObject {
    /// This device's identity on the transport.
    var localPeer: PeerID { get }
    /// Peers currently connected, in connection order.
    var connectedPeers: [PeerID] { get }
    /// Event callback. Set it before calling `start()`.
    var onEvent: ((TransportEvent) -> Void)? { get set }
    /// Sends `data` to each of `peers`. An empty list is a no-op.
    func send(_ data: Data, to peers: [PeerID], mode: SendMode) throws
    /// Sends `data` to every connected peer. Errors are logged, never thrown.
    func broadcast(_ data: Data, mode: SendMode)
    /// Begins advertising/browsing/accepting connections. Idempotent.
    func start()
    /// Disconnects and stops all radio activity.
    func stop()
}

public extension Transport {
    /// Sends `data` to a single peer.
    func send(_ data: Data, to peer: PeerID, mode: SendMode = .reliable) throws {
        try send(data, to: [peer], mode: mode)
    }
}
