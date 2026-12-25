import Foundation
import Networking

/// The join screen's state machine: browsing → connecting to a host → joined, or failed with a retry.
/// Kept free of MultipeerConnectivity so it is testable; the view feeds it the transport's progress.
public struct JoinFlow: Equatable, Sendable {
    /// Where the join attempt is.
    public enum Status: Equatable, Sendable {
        /// Looking for hosts; nothing chosen.
        case browsing
        /// Waiting for this host to accept.
        case connecting(DiscoveredHost)
        /// The host accepted; hand over to the session.
        case joined(DiscoveredHost)
        /// The attempt failed with a message suitable for the UI.
        case failed(DiscoveredHost, message: String)
    }

    /// Current status.
    public private(set) var status: Status = .browsing

    /// Creates a flow in `.browsing`.
    public init() {}

    /// The host being joined, joined, or that failed.
    public var host: DiscoveredHost? {
        switch status {
        case .browsing: return nil
        case let .connecting(h), let .joined(h), let .failed(h, _): return h
        }
    }

    /// True while waiting for a host (taps on other hosts are ignored).
    public var isConnecting: Bool {
        if case .connecting = status { return true }
        return false
    }

    /// The failure message, if the last attempt failed.
    public var failureMessage: String? {
        if case let .failed(_, message) = status { return message }
        return nil
    }

    /// Starts joining `host`. Returns false (no change) while another attempt is in progress or after joining.
    @discardableResult
    public mutating func begin(_ host: DiscoveredHost) -> Bool {
        switch status {
        case .browsing, .failed:
            status = .connecting(host)
            return true
        case .connecting, .joined:
            return false
        }
    }

    /// The transport connected to `peer`. Returns the host to hand to `ClientSession` if it is the one we asked.
    @discardableResult
    public mutating func connected(to peer: PeerID) -> DiscoveredHost? {
        guard case let .connecting(h) = status, h.peer == peer else { return nil }
        status = .joined(h)
        return h
    }

    /// The current attempt failed.
    public mutating func fail(_ message: String) {
        guard case let .connecting(h) = status else { return }
        status = .failed(h, message: message)
    }

    /// Tries the failed host again; returns it so the caller can re-invite, or `nil` if nothing failed. If `listed`
    /// has another phone for the same game now (`HostTakeover`), that one.
    @discardableResult
    public mutating func retry(listed: [DiscoveredHost] = []) -> DiscoveredHost? {
        guard case let .failed(failed, _) = status else { return nil }
        let h = listed.first { $0.rejoinToken != nil && $0.rejoinToken == failed.rejoinToken } ?? failed
        status = .connecting(h)
        return h
    }

    /// Gives up and goes back to browsing.
    public mutating func cancel() { status = .browsing }

    /// Hosts sorted for display: by session name (case-insensitive), then by peer for stability.
    public static func sorted(_ hosts: [DiscoveredHost]) -> [DiscoveredHost] {
        hosts.sorted { a, b in
            let c = a.sessionName.localizedCaseInsensitiveCompare(b.sessionName)
            return c == .orderedSame ? a.peer < b.peer : c == .orderedAscending
        }
    }
}
