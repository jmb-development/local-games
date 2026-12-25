import Foundation
import GameCore

/// Which side of a nearby game this phone is.
public enum NearbyRole: Hashable, Sendable {
    /// Advertise a game with this name.
    case host(sessionName: String)
    /// Look for games and join one.
    case client
}

/// Progress of a client's join attempt.
public enum NearbyJoinState: Hashable, Sendable {
    /// Not trying to join.
    case idle
    /// Asking this host to let us in (retries included, `InviteRetryPolicy`).
    case inviting(PeerID)
    /// Connected to this host.
    case connected(PeerID)
    /// The attempt failed; the message is suitable for the UI.
    case failed(String)
}

/// A transport for phones in the same room: discovery, joining and the message pipe. The Join and Rejoin screens
/// and `AppModel` use only this; on a phone it is `DirectLinkTransport` (`NearbyRadio.make`).
@MainActor
public protocol NearbyTransport: Transport {
    /// Host or client.
    var role: NearbyRole { get }
    /// Client role: games currently visible.
    var discoveredHosts: [DiscoveredHost] { get }
    /// Client role: join progress.
    var joinState: NearbyJoinState { get }
    /// Client role: which attempt of the current join this is (1 = first; 0 when not joining).
    var inviteAttempt: Int { get }
    /// True between `start()` and `stop()`.
    var isRunning: Bool { get }
    /// Host role: the game's rejoin token (`HostSession.rejoinToken`), advertised so a relaunched phone finds this
    /// game again. Set before `start()`.
    var rejoinToken: String? { get set }
    /// Client role: asks `host` to let us in. Watch `joinState`; on success `.peerConnected(host.peer)` fires.
    func invite(_ host: DiscoveredHost)
}

/// Makes the nearby transport.
@MainActor
public enum NearbyRadio {
    /// The phone's nearby transport (`DirectLinkTransport`), or nil where Network.framework does not exist (Linux,
    /// where tests use `InMemoryNetwork`).
    public static func make(displayName: String, role: NearbyRole) -> (any NearbyTransport)? {
        #if canImport(Network)
        return DirectLinkTransport(displayName: displayName, role: role)
        #else
        return nil
        #endif
    }
}
