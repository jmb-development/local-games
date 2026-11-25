import XCTest
import GameCore
@testable import Networking

/// The lag profiles same-room play is tested under: the local radio (no added lag) and a FaceTime-like link.
let localPlayLagProfiles: [SimulatedLag] = [.off, .faceTime]

/// A transport that counts `restartDiscovery()` calls and otherwise passes everything to `base`. With
/// `pausable: false` it stands in for a transport that can't pause discovery (FaceTime).
@MainActor
final class DiscoverySpyTransport: Transport {
    let base: any Transport
    let pausable: Bool
    private(set) var restarts = 0
    /// Every `setDiscoverable` call, in order.
    private(set) var discoverableCalls: [Bool] = []
    /// Bytes of every message sent (to look for pings).
    private(set) var sent: [Data] = []

    init(wrapping base: any Transport, pausable: Bool = true) {
        self.base = base
        self.pausable = pausable
    }

    var canPauseDiscovery: Bool { pausable && base.canPauseDiscovery }
    func setDiscoverable(_ discoverable: Bool) {
        discoverableCalls.append(discoverable)
        base.setDiscoverable(discoverable)
    }

    var localPeer: PeerID { base.localPeer }
    var connectedPeers: [PeerID] { base.connectedPeers }
    var onEvent: ((TransportEvent) -> Void)? {
        get { base.onEvent }
        set { base.onEvent = newValue }
    }
    func send(_ data: Data, to peers: [PeerID], mode: SendMode) throws {
        sent.append(data)
        try base.send(data, to: peers, mode: mode)
    }
    func start() { base.start() }
    func stop() { base.stop() }
    func reconnect(to peer: PeerID) { base.reconnect(to: peer) }
    func restartDiscovery() {
        restarts += 1
        base.restartDiscovery()
    }
}

/// Phones in one room on an `InMemoryNetwork`, each behind the made-up lag of `lag` (as `AppModel` wraps them), with
/// one `ManualBotClock` for every session's seat holds and waits, so a test can skip a minute and a half at once.
/// Messages still take real (lagged) time: wait for them with `waitUntil`.
@MainActor
final class LocalPlayTable {
    let lag: SimulatedLag
    let network: InMemoryNetwork
    let clock = ManualBotClock()
    let host: HostSession
    /// Each client's session, by seat (index 0 is the first joiner). `relaunch` replaces one.
    private(set) var clients: [ClientSession]
    let players: [PlayerInfo]
    /// The radio endpoint under each phone (host first); `relaunch` replaces a client's.
    private(set) var radios: [InMemoryTransport]
    /// The host's transport as the session sees it.
    let hostTransport: DiscoverySpyTransport

    init(clients count: Int, lag: SimulatedLag, games: [AnyGame] = allTestGames,
         hostGrace: TimeInterval = HostSession.defaultReconnectGrace,
         clientGrace: TimeInterval = ClientSession.defaultReconnectGrace) {
        self.lag = lag
        let net = InMemoryNetwork(peerCount: count + 1)
        network = net
        radios = net.transports
        let people = testPlayers(count + 1)
        players = people
        hostTransport = DiscoverySpyTransport(wrapping: Self.wrap(net[0], lag: lag))
        host = HostSession(transport: hostTransport, me: people[0], sessionName: "Kitchen table", games: games,
                           reconnectGrace: hostGrace)
        host.clock = clock
        clients = (0..<count).map { i in
            let c = ClientSession(transport: Self.wrap(net[i + 1], lag: lag), me: people[i + 1], games: games,
                                  reconnectGrace: clientGrace)
            return c
        }
        for c in clients { c.clock = clock }
    }

    static func wrap(_ radio: InMemoryTransport, lag: SimulatedLag) -> any Transport {
        guard let settings = lag.settings else { return radio }
        return LaggedTransport(wrapping: radio, settings: settings)
    }

    /// Generous: a few lagged round trips.
    var timeout: TimeInterval { lag == .off ? 2 : 6 }

    /// Waits until every client is in the lobby.
    func joined() async -> Bool {
        await waitUntil(timeout: timeout) {
            self.clients.allSatisfy(\.hasJoined) && self.host.lobby.players.count == self.clients.count + 1
        }
    }

    /// Starts `gameID` once everyone joined and waits until every phone plays it.
    func start(_ gameID: String) async -> Bool {
        guard await joined() else { return false }
        host.selectGame(gameID)
        _ = await waitUntil(timeout: timeout) { self.clients.allSatisfy { $0.lobby.selectedGameID == gameID } }
        guard host.startGame(seed: 1) else { return false }
        return await waitUntil(timeout: timeout) { self.clients.allSatisfy { $0.phase.kind == .playing } }
    }

    /// The typed runtime of `session` while it plays.
    func context<G: GameDefinition>(_ type: G.Type, _ session: any PlaySession) -> GameViewContext<G>? {
        session.phase.runtime as? GameViewContext<G>
    }

    /// The host's authoritative Tally state.
    func tallyState() throws -> TallyGame.State {
        try GameCoding.decode(TallyGame.State.self, from: XCTUnwrap(host.debugStateData()))
    }

    /// The Tally counts after `bumps` (phone index to bump count: 0 is the host, `i + 1` is client `i`), in the
    /// running match's seat order, which depends on who joined first (lag reorders joins).
    func tally(_ bumps: [Int: Int]) -> [Int]? {
        guard let seats = try? tallyState().players else { return nil }
        return seats.map { pid in players.firstIndex { $0.id == pid }.flatMap { bumps[$0] } ?? 0 }
    }

    // MARK: Radio events

    /// The host's phone drops off the radio (suspended, or out of range).
    func dropHost() { network.disconnect(radios[0]) }

    /// The host is back on the radio: every client's link to it comes back.
    func reconnectHost() {
        for radio in radios.dropFirst() where radio.isStarted { network.connect(radio, to: radios[0]) }
    }

    /// Client `i` drops off the radio.
    func drop(client i: Int) { network.disconnect(radios[i + 1]) }

    /// Client `i` is back on the radio.
    func reconnect(client i: Int) { network.connect(radios[i + 1], to: radios[0]) }

    /// Client `i`'s app is killed and opened again: a new radio identity (new `PeerID`), the same player. With
    /// `zombie` the old link stays up and silent, as when the host hasn't noticed the old phone is gone; otherwise
    /// the old link drops at once. `rejoiningMatchID` is the match the saved rejoin record names. Like the app, the
    /// new session knows which host it is rejoining. Returns the new session, which says hello on its own.
    @discardableResult
    func relaunch(client i: Int, zombie: Bool = false, rejoiningMatchID: String? = nil) -> ClientSession {
        let old = radios[i + 1]
        old.onEvent = nil                       // the old app is gone: nothing answers on the old link
        if !zombie { old.stop() }
        let fresh = network.addPeer(named: "relaunched-\(i)-\(network.transports.count)")
        radios[i + 1] = fresh
        let session = ClientSession(transport: Self.wrap(fresh, lag: lag), me: players[i + 1], games: host.games,
                                    host: radios[0].localPeer, rejoiningMatchID: rejoiningMatchID)
        session.clock = clock
        clients[i] = session
        return session
    }
}
