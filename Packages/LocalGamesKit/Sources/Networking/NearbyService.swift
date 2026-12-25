import Foundation
import GameCore

/// Limits and keys shared by everything that advertises or finds a nearby game (`DirectLinkTransport`,
/// `DirectAdvert`, the rejoin record). The radio's own constants are `DirectLinkService`.
public enum NearbyService {
    /// Discovery-info key carrying the host's session name.
    public static let sessionNameKey = "name"
    /// Discovery-info key carrying the hosted game's rejoin token (`HostSession.rejoinToken`), so a phone
    /// rejoining after a relaunch finds the same game although its radio identity (`PeerID`) is new on both sides
    /// of a restart. A random token made fresh for each hosted game, never the host's lasting `PlayerID`: anyone
    /// nearby can read discovery info, and it must not follow a child from one game to the next.
    public static let rejoinTokenKey = "rejoin"
    /// Longest rejoin token advertised; longer ones are left out rather than cut (a cut token never matches).
    public static let maxRejoinTokenBytes = 64
    /// Longest session name advertised, in UTF-8 bytes. A Bonjour TXT entry (`name=value`) must fit in 255 bytes.
    static let maxSessionNameBytes = 200

    /// A display name fit for a `PeerID` on a radio: trimmed, no `#` (it separates the random suffix), at most 58
    /// UTF-8 bytes so the name and its 5-byte `#suffix` fit a 63-byte Bonjour instance name. "Player" if empty.
    static func peerDisplayName(_ name: String) -> String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines).filter { $0 != "#" }
        let out = clamp(cleaned, maxUTF8Bytes: 58)
        return out.isEmpty ? "Player" : out
    }

    /// `string` cut to at most `maxUTF8Bytes` UTF-8 bytes without splitting a character. Bonjour's limits (instance
    /// names 63 bytes, TXT entries 255 bytes) count bytes, not `Character`s: one emoji can be 25 bytes.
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

/// How a client retries joining a host (`DirectLinkTransport.invite`): each attempt is a fresh connection. Issue 75:
/// two phones side by side at an airport saw each other's games but every join failed. Pure, so the numbers are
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
    /// The hosted game's rejoin token, if the host advertises it (`NearbyService.rejoinTokenKey`).
    public let rejoinToken: String?
    /// The host's claim to that game (`HostTakeover`).
    public let claim: HostClaim
    /// Identity for lists.
    public var id: PeerID { peer }

    /// Creates a discovered host. Without a claim it counts as the game's first host with nobody there yet.
    public init(peer: PeerID, sessionName: String, rejoinToken: String? = nil, claim: HostClaim? = nil) {
        self.peer = peer
        self.sessionName = sessionName
        self.rejoinToken = rejoinToken
        self.claim = claim ?? HostClaim(isFirm: false, term: 0, peer: peer)
    }

    /// `hosts` with each game listed once: when two phones host the same game (one is taking over from the other),
    /// only the one that will go on with it. A phone that died can still be listed for a while, so one that didn't
    /// answer (`failures`: how often) comes after one that might.
    static func oncePerGame(_ hosts: [DiscoveredHost], failures: [HostClaim: Int] = [:]) -> [DiscoveredHost] {
        func isBetter(_ a: DiscoveredHost, than b: DiscoveredHost) -> Bool {
            let (x, y) = (failures[a.claim] ?? 0, failures[b.claim] ?? 0)
            return x != y ? x < y : a.claim.outranks(b.claim)
        }
        return hosts.filter { host in
            guard let token = host.rejoinToken else { return true }
            return !hosts.contains { $0.rejoinToken == token && isBetter($0, than: host) }
        }
    }
}
