import Foundation
import GameCore
import Networking

/// What a phone that joined a nearby game remembers, so that if the app is closed or crashes it can offer
/// "Rejoin Ava's game?" on the next launch and go straight back to the same host (found by the game's random
/// `rejoinToken`, since both radio identities change with a relaunch; the host's lasting `PlayerID` is never
/// advertised). Saved when the host lets this phone in and refreshed as matches
/// start and end; cleared by a proper Leave or when the session ends any way but a lost connection.
public struct RejoinRecord: Codable, Hashable, Sendable {
    /// The hosted game's rejoin token (`LobbyState.rejoinToken`), which its host advertises while it runs.
    public var rejoinToken: String
    /// The name the host's game goes by, e.g. "Ava's game".
    public var sessionName: String
    /// The match this phone was in (`ClientSession.matchID`), if any.
    public var matchID: String?
    /// When this phone last heard from the session.
    public var savedAt: Date

    /// Creates a record.
    public init(rejoinToken: String, sessionName: String, matchID: String?, savedAt: Date) {
        self.rejoinToken = rejoinToken
        self.sessionName = sessionName
        self.matchID = matchID
        self.savedAt = savedAt
    }

    /// How long a record is offered: long enough to reopen the app and find the game still on, short enough that
    /// a game from yesterday never shows up.
    public static let freshness: TimeInterval = 10 * 60

    /// True while the record is worth offering at `now` (a clock that went backwards doesn't count as fresh).
    public func isFresh(at now: Date) -> Bool {
        let age = now.timeIntervalSince(savedAt)
        return age >= 0 && age < Self.freshness
    }

    /// The nearby host this record points to, if it is among `hosts`.
    public func host(in hosts: [DiscoveredHost]) -> DiscoveredHost? {
        hosts.first { $0.rejoinToken == rejoinToken }
    }

    /// Home's question: "Rejoin Ava's game?".
    public var question: String { "Rejoin \(sessionName)?" }
}

/// Where the rejoin record lives.
@MainActor
public protocol RejoinStore: AnyObject {
    /// The saved record, if any.
    func load() -> RejoinRecord?
    /// Saves (replaces) the record.
    func save(_ record: RejoinRecord)
    /// Forgets the record.
    func clear()
}

/// A rejoin record in `UserDefaults` (survives the app being closed or crashing).
@MainActor
public final class UserDefaultsRejoinStore: RejoinStore {
    /// The `UserDefaults` key.
    public static let key = "LocalGames.rejoin"
    let defaults: UserDefaults

    /// Creates a store over `defaults`.
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func load() -> RejoinRecord? {
        guard let data = defaults.data(forKey: Self.key) else { return nil }
        return try? JSONDecoder().decode(RejoinRecord.self, from: data)
    }

    public func save(_ record: RejoinRecord) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        defaults.set(data, forKey: Self.key)
    }

    public func clear() { defaults.removeObject(forKey: Self.key) }
}

/// A rejoin record in memory (tests, previews).
@MainActor
public final class InMemoryRejoinStore: RejoinStore {
    /// The record.
    public var record: RejoinRecord?

    /// Creates an empty store.
    public init(record: RejoinRecord? = nil) { self.record = record }

    public func load() -> RejoinRecord? { record }
    public func save(_ record: RejoinRecord) { self.record = record }
    public func clear() { record = nil }
}
