import Foundation
import GameCore

// When the host drops, another phone takes over and the game goes on.
//
// - The host names a stand-in (`LobbyState.standInID`) and keeps it up to date with the running match
//   (`WireMessage.standIn`): the whole state, about once a second while it changes. The stand-in mirrors the lobby
//   like everyone else, so between the two it can host.
// - When the host has been missing for `HostTakeover.delay` (link lost, or its app in the background), the stand-in
//   starts hosting the same game (`ClientSession.onTakeOver`, `HostSession.init(takingOver:...)`). Everyone else looks
//   for the game by its rejoin token rather than by the phone that hosted it, and lands with the new host.
// - Every seat is held for whoever isn't back yet, the old host's too (`HostSession.reconnectGrace`): the old host
//   comes back as an ordinary player, in the same seat.
// - Two phones can both think they host (the stand-in lost the host, but the host was fine; or the old host came back
//   to a game that had moved on). Both advertise a `HostClaim`; the lower one gives way and joins the other.

/// The numbers for passing the host on. (How long seats are held is `HostSession.defaultReconnectGrace`.)
public enum HostTakeover {
    /// How long the host has to be missing before the stand-in takes over: long enough to glance at a message, short
    /// enough that nobody wanders off.
    public static let delay: TimeInterval = 10
    /// The stand-in waits this much longer, at most, while it can still see the host's game nearby: it is probably the
    /// one that dropped, and is about to get back in.
    public static let extraDelayWhileVisible: TimeInterval = 10
    /// How often it looks again meanwhile.
    static let recheck: TimeInterval = 2
    /// A phone that stopped hosting because another one had taken over, and then can't find that one, hosts again after
    /// this much more than `delay`: together, enough for two tries at connecting to it.
    static let extraDelayAfterYielding: TimeInterval = 15
    /// The running match goes to the stand-in at most this often.
    public static let snapshotInterval: TimeInterval = 1
    /// A host that watches for another phone hosting the same game looks afresh this often.
    static let rivalWatch: TimeInterval = 20
    /// How long a host with nobody there watches: friends it lost may have gone on without it.
    static let lonelyWatch: TimeInterval = 10 * 60
    /// How long a host ignores a claim it gave way to but couldn't reach: a phone that died can go on being listed
    /// nearby for minutes. Each time in vain makes it four times as long.
    static func ghostTime(tries: Int) -> TimeInterval { 60 * pow(4, Double(max(0, min(tries, 5) - 1))) }
    /// Sent among the game versions in `hello` (no game has this id) by phones that can stand in and follow a game to a
    /// new host. 1.0 can't, and is told the game ended instead.
    static let versionKey = "#takeover"
}

/// A phone's right to host one particular game, advertised with it, so that when two phones host the same game they
/// agree on which one goes on.
public struct HostClaim: Hashable, Codable, Sendable {
    /// Somebody else's phone is with this host.
    public var isFirm: Bool
    /// Higher for later hosts of the same game: the first host is 0, and each stand-in named gets a new, higher one.
    public var term: Int
    /// The hosting phone, to break a tie the same way on both.
    public var peer: PeerID

    public init(isFirm: Bool, term: Int, peer: PeerID) {
        self.isFirm = isFirm
        self.term = term
        self.peer = peer
    }

    /// True when this claim wins: a host with friends beats one without, then the later host wins.
    public func outranks(_ other: HostClaim) -> Bool {
        if isFirm != other.isFirm { return isFirm }
        if term != other.term { return term > other.term }
        return tieBreaker > other.tieBreaker
    }

    /// The random part of the peer's id: the name in front can differ between phones.
    private var tieBreaker: Substring { peer.rawValue.split(separator: "#").last ?? "" }
}

/// What the stand-in needs beyond the lobby to go on hosting.
public struct HostSnapshot: Codable, Hashable, Sendable {
    /// The running match. The state is everything the host knows, other players' secrets included, as on any host.
    public struct Match: Codable, Hashable, Sendable {
        public var gameID: String
        public var seed: UInt64
        /// Seat order at the start.
        public var players: [PlayerInfo]
        /// Who is still in it.
        public var active: [PlayerID]
        /// The game's `State`, encoded.
        public var state: Data
        /// The pending scheduled tick: its delay, and how much of it had passed.
        public var tickDelay: TimeInterval?
        public var tickWaited: TimeInterval
    }

    /// `HostClaim.term` for the phone this was sent to.
    public var term: Int
    /// The last view sequence number the host used.
    public var viewSeq: Int
    /// `nil` in the lobby and on the results screen.
    public var match: Match?
}

/// Everything a phone starts hosting an existing game from (`HostSession.init(takingOver:...)`).
public struct TakenOverGame {
    public var snapshot: HostSnapshot
    /// The lobby as this phone last saw it.
    public var lobby: LobbyState
    /// The finished match on the results screen, if that is where the game was.
    public var finished: (game: AnyGame, result: GameResult)?
    /// True when the old host left on purpose: their seat isn't held.
    public var hostLeft: Bool
    /// Hosts this phone gave way to earlier and then couldn't find, and how often.
    public var unreachable: [HostClaim: Int] = [:]
}

/// Everything a phone that stopped hosting needs to join the phone that took over (`ClientSession.init(following:...)`).
public struct FollowedGame {
    /// Its own last snapshot, to host again from if the other phone can't be found after all.
    public var snapshot: HostSnapshot
    public var lobby: LobbyState
    public var matchID: String?
    /// The claim it gave way to.
    public var rival: HostClaim
    /// `TakenOverGame.unreachable`, from before.
    public var unreachable: [HostClaim: Int]
}
