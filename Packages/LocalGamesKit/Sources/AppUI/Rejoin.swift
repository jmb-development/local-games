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

/// The rejoin screen's search for the saved game (`RejoinView`): looking, joining (an invitation out, or a short
/// wait before the next one) or not found. "Can't find …" shows only in `.notFound` and stays up until Try again
/// or the game turns up, so it never flickers while an invitation is retried. After `maxFailures` failed
/// invitations in a row it stops asking until Try again.
struct RejoinSearch: Equatable {
    enum Status: Equatable { case looking, joining, notFound }

    /// Failed invitations in a row before giving up.
    static let maxFailures = 3

    private(set) var status: Status = .looking
    private(set) var failures = 0
    /// True once `searchedLong` came, even if an invitation was out then: a later fall back to looking shows
    /// "Can't find …" at once instead of waiting for a timer that already fired.
    private(set) var timeRanOut = false

    /// True once `maxFailures` invitations failed: no more until Try again.
    var gaveUp: Bool { failures >= Self.maxFailures }
    /// Whether the "Can't find …" card shows.
    var showsNotFound: Bool { status == .notFound }

    /// The game showed up nearby. Returns true when an invitation should go out now.
    mutating func hostFound() -> Bool {
        guard status == .looking || (status == .notFound && !gaveUp) else { return false }
        status = .joining
        return true
    }

    /// The invitation failed. Returns true when it should be retried after a moment (status stays `.joining`, so
    /// nothing flickers); false once it gave up (status `.notFound`).
    mutating func inviteFailed() -> Bool {
        failures += 1
        if gaveUp {
            status = .notFound
            return false
        }
        return true
    }

    /// The moment to retry came, but the game is no longer listed nearby: back to looking, or straight to
    /// "Can't find …" if the search already ran out of time.
    mutating func hostMissing() {
        if status == .joining { status = timeRanOut ? .notFound : .looking }
    }

    /// Looked for a while (`RejoinView.notFoundDelay`) without getting in. Remembered when an invitation is out.
    mutating func searchedLong() {
        timeRanOut = true
        if status == .looking { status = .notFound }
    }

    /// Try again: start over, with a fresh count of failures and a fresh search time.
    mutating func tryAgain() {
        failures = 0
        timeRanOut = false
        status = .looking
    }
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
