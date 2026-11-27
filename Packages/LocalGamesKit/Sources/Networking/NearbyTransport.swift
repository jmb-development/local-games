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
/// and `AppModel` use only this, so the radio underneath can be MultipeerConnectivity (`MultipeerTransport`) or
/// Network.framework's direct peer-to-peer link (`DirectLinkTransport`).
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

/// Which radio nearby games use. Every phone in a game must use the same one: each only sees games on its own.
public enum NearbyLink: String, CaseIterable, Identifiable, Hashable, Sendable {
    /// MultipeerConnectivity, the 1.0 radio (`MultipeerTransport`). Kept as a fallback test builds can switch to.
    case multipeer
    /// Network.framework, phone to phone over peer-to-peer Wi-Fi, never cellular (`DirectLinkTransport`). The
    /// default from 1.1.
    case direct

    public var id: String { rawValue }

    /// The radio when nothing was chosen, and the only one in App Store builds.
    public static let standard: NearbyLink = .direct

    public var title: String {
        switch self {
        case .multipeer: return "Classic"
        case .direct: return "Direct"
        }
    }
}

/// Makes the nearby transport for a `NearbyLink`.
@MainActor
public enum NearbyRadio {
    /// A transport on `link`, or nil where that radio does not exist (Linux, where tests use `InMemoryNetwork`).
    public static func make(displayName: String, role: NearbyRole, link: NearbyLink) -> (any NearbyTransport)? {
        switch link {
        case .multipeer:
            #if canImport(MultipeerConnectivity)
            return MultipeerTransport(displayName: displayName, role: role)
            #else
            return nil
            #endif
        case .direct:
            #if canImport(Network)
            return DirectLinkTransport(displayName: displayName, role: role)
            #else
            return nil
            #endif
        }
    }
}
