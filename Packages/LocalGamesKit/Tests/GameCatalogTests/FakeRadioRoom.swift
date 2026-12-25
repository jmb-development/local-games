import Foundation
import GameCatalog
import GameCore
@testable import AppUI
@testable import Networking

/// Phones in a room, for tests: a stand-in for `DirectLinkTransport` that finds, joins, loses and finds hosts again the
/// way it does (rejoin tokens and claims included), without a radio. Nothing happens until `settle()`, which runs
/// everything that is waiting, in order.
@MainActor
final class FakeRadioRoom {
    private(set) var radios: [FakeRadio] = []
    /// Phones that can't hear the others: out of range.
    var outOfRange: Set<String> = []
    /// Phones that died but are still listed nearby, and phones whose attempts to join fail for now.
    var ghosts: [DiscoveredHost] = []
    var cannotJoin: Set<String> = []
    /// Phones that wandered off together: they hear each other, not the ones left behind.
    private var otherRoom: Set<String> = []

    func splitOff(_ names: Set<String>) {
        otherRoom = names
        for radio in radios { radio.dropLinksOutOfReach() }
        changed()
    }

    func reunite() {
        otherRoom = []
        changed()
    }
    private var queue: [() -> Void] = []
    private var nextNumber = 1

    func makeRadio(phone: String, role: NearbyRole) -> FakeRadio {
        let radio = FakeRadio(room: self, phone: phone, number: nextNumber, role: role)
        nextNumber += 1
        radios.append(radio)
        return radio
    }

    func later(_ work: @escaping () -> Void) { queue.append(work) }

    /// Runs what is waiting until nothing is.
    func settle() {
        var steps = 0
        while !queue.isEmpty {
            queue.removeFirst()()
            steps += 1
            precondition(steps < 200_000, "the phones never settle")
        }
    }

    func canHear(_ a: FakeRadio, _ b: FakeRadio) -> Bool {
        a.phone == b.phone || (!outOfRange.contains(a.phone) && !outOfRange.contains(b.phone)
            && otherRoom.contains(a.phone) == otherRoom.contains(b.phone))
    }

    /// Who is there or advertising changed: every phone that is looking hears about it.
    func changed() {
        later { [weak self] in
            guard let self else { return }
            for radio in self.radios where radio.isRunning && !radio.isAsleep { radio.look() }
        }
    }

    /// `phone` walks out of range: its links drop, on both ends.
    func walkAway(_ phone: String) {
        outOfRange.insert(phone)
        for radio in radios where radio.phone == phone { radio.dropLinks() }
        changed()
    }

    func comeBack(_ phone: String) {
        outOfRange.remove(phone)
        changed()
    }

    /// iOS ends `phone`'s app: its radios are gone without a word, and the others see the links drop.
    func kill(_ phone: String) {
        for radio in radios where radio.phone == phone {
            radio.onEvent = nil
            radio.stop()
        }
        radios.removeAll { $0.phone == phone }
    }
}

@MainActor
final class FakeRadio: NearbyTransport {
    unowned let room: FakeRadioRoom
    let phone: String
    let localPeer: PeerID
    let role: NearbyRole
    private(set) var isRunning = false
    private(set) var connectedPeers: [PeerID] = []
    private(set) var discoveredHosts: [DiscoveredHost] = []
    private(set) var joinState = NearbyJoinState.idle
    private(set) var inviteAttempt = 0
    private(set) var isDiscoverable = true
    private(set) var isWatching = false
    var onEvent: ((TransportEvent) -> Void)?
    var onRival: ((HostClaim) -> Void)?
    var rejoinToken: String?
    var claim: HostClaim? { didSet { if claim != oldValue { room.changed() } } }
    private var links: [PeerID: FakeRadio] = [:]
    private var target: (peer: PeerID, game: String?)?
    /// iOS suspended the app: links stay up, but nothing is heard until it wakes.
    var isAsleep = false {
        didSet {
            guard !isAsleep else { return }
            let heard = unheard
            unheard = []
            for work in heard { room.later(work) }
            room.changed()
        }
    }
    private var unheard: [() -> Void] = []

    init(room: FakeRadioRoom, phone: String, number: Int, role: NearbyRole) {
        self.room = room
        self.phone = phone
        self.role = role
        localPeer = PeerID("\(phone)#\(number)")
    }

    private var isHost: Bool { if case .host = role { return true } else { return false } }

    private func hear(_ event: TransportEvent) {
        let work = { [weak self] in
            guard let self, self.isRunning || event.isDisconnect else { return }
            self.onEvent?(event)
        }
        if isAsleep { unheard.append(work) } else { room.later(work) }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        room.changed()
    }

    func stop() {
        guard isRunning else { return }
        dropLinks()
        isRunning = false
        discoveredHosts = []
        target = nil
        room.changed()
    }

    func stopAfterFlushing() { room.later { self.stop() } }

    func dropLinksOutOfReach() { dropLinks { !self.room.canHear($0, self) } }

    func dropLinks(where gone: (FakeRadio) -> Bool = { _ in true }) {
        for (peer, other) in links where gone(other) {
            links[peer] = nil
            connectedPeers.removeAll { $0 == peer }
            if joinState == .connected(peer) { joinState = .idle }
            hear(.peerDisconnected(peer))
            other.lost(localPeer)
        }
    }

    private func lost(_ peer: PeerID) {
        guard links.removeValue(forKey: peer) != nil else { return }
        connectedPeers.removeAll { $0 == peer }
        if joinState == .connected(peer) { joinState = .idle }
        hear(.peerDisconnected(peer))
    }

    /// Reads what is advertised nearby.
    func look() {
        let hosts = room.ghosts + room.radios.filter {
            $0 !== self && $0.isHost && $0.isRunning && !$0.isAsleep && $0.isDiscoverable && room.canHear($0, self)
        }.map { radio -> DiscoveredHost in
            // Through the real TXT record, both ways.
            guard case let .host(name) = radio.role else { fatalError() }
            return DirectAdvert.host(txt: DirectAdvert.txt(peer: radio.localPeer, sessionName: name,
                                                           rejoinToken: radio.rejoinToken, claim: radio.claim))!
        }
        if isHost {
            guard isWatching else { return }
            for host in hosts where host.rejoinToken == rejoinToken && rejoinToken != nil { onRival?(host.claim) }
            return
        }
        guard connectedPeers.isEmpty else { return }
        discoveredHosts = DiscoveredHost.oncePerGame(hosts)
        retry()
    }

    private func retry() {
        guard let target, connectedPeers.isEmpty else { return }
        if let host = discoveredHosts.first(where: { target.game != nil && $0.rejoinToken == target.game })
            ?? discoveredHosts.first(where: { $0.peer == target.peer }) { invite(host) }
    }

    func invite(_ host: DiscoveredHost) {
        guard joinState != .inviting(host.peer) else { return }
        joinState = .inviting(host.peer)
        room.later { [weak self] in
            guard let self, self.isRunning, self.joinState == .inviting(host.peer), !self.isAsleep else { return }
            guard let far = self.room.radios.first(where: { $0.localPeer == host.peer }), far.isRunning, !far.isAsleep,
                  self.room.canHear(far, self), !self.room.cannotJoin.contains(self.phone) else {
                self.joinState = .failed("gone")
                return
            }
            self.target = nil
            self.joinState = .connected(host.peer)
            self.links[far.localPeer] = far
            self.connectedPeers.append(far.localPeer)
            far.links[self.localPeer] = self
            far.connectedPeers.append(self.localPeer)
            far.hear(.peerConnected(self.localPeer))
            self.hear(.peerConnected(far.localPeer))
        }
    }

    func send(_ data: Data, to peers: [PeerID], mode: SendMode) throws {
        guard isRunning else { throw TransportError.notStarted }
        for peer in peers {
            guard let far = links[peer] else { throw TransportError.notConnected(peer) }
            far.hear(.message(data, from: localPeer))
        }
    }

    var canPauseDiscovery: Bool { isHost }
    func setDiscoverable(_ discoverable: Bool) {
        isDiscoverable = discoverable
        room.changed()
    }
    func restartDiscovery() { room.changed() }
    func reconnect(to peer: PeerID) { reconnect(to: peer, game: nil) }
    func reconnect(to peer: PeerID, game: String?) {
        target = (peer, game)
        room.changed()
    }
    var followsGame: Bool { !isHost }
    func sees(game: String?) -> Bool { discoveredHosts.contains { $0.rejoinToken == game } }
    func giveUp(on host: PeerID) {
        guard let far = links[host] else { return }
        lost(host)
        far.lost(localPeer)
    }
    func watchForRivals(_ watch: Bool) {
        isWatching = watch
        if watch { room.changed() }
    }
}

private extension TransportEvent {
    var isDisconnect: Bool { if case .peerDisconnected = self { return true } else { return false } }
}

/// One person's phone in a `FakeRadioRoom`, running the app's own `AppModel`.
@MainActor
final class FakePhone {
    let name: String
    let room: FakeRadioRoom
    let clock: ManualBotClock
    private let rejoin = InMemoryRejoinStore()
    private(set) var model: AppModel!

    init(_ name: String, in room: FakeRadioRoom, clock: ManualBotClock) {
        self.name = name
        self.room = room
        self.clock = clock
        launch()
    }

    var id: PlayerID { PlayerID("player-\(name)") }
    var host: HostSession? { model.activeSession?.host }
    var client: ClientSession? { model.activeSession?.client }
    var session: (any PlaySession)? { model.activeSession?.session }
    var seats: [String] { session?.lobby.players.map(\.name) ?? [] }
    var isPlaying: Bool { session?.phase.kind == .playing && client?.isReconnecting != true }

    private func launch() {
        let store = InMemoryProfileStore(profile: PlayerProfile(id: id, name: name, avatar: "hare.fill"))
        model = AppModel(games: GameCatalog.all, store: store, hostTransport: { [room, name] _, sessionName in
            room.makeRadio(phone: name, role: .host(sessionName: sessionName))
        }, labsAvailable: false, rejoin: rejoin)
        model.nearbyClientForTests = { [room, name] in room.makeRadio(phone: name, role: .client) }
        model.sessionClockForTests = clock
    }

    func hostGame(_ gameID: String) {
        model.host(sessionName: "\(name)'s game", gameID: gameID)
        room.settle()
    }

    /// Join, as the Join screen does it (or the Rejoin screen, given the record it was opened with).
    @discardableResult
    func join(rejoining record: RejoinRecord? = nil) -> Bool {
        guard let radio = model.makeNearbyClient() else { return false }
        radio.start()
        room.settle()
        guard let game = record.map({ $0.host(in: radio.discoveredHosts) }) ?? radio.discoveredHosts.first else { return false }
        radio.invite(game)
        room.settle()
        guard case let .connected(peer) = radio.joinState else { return false }
        model.join(transport: radio, host: peer, rejoining: record)
        room.settle()
        return true
    }

    private var radios: [FakeRadio] { room.radios.filter { $0.phone == name && $0.isRunning } }

    /// Another app in front, and iOS suspends this one.
    func switchAway() {
        model.sceneDidEnterBackground()
        host?.enterBackground()
        client?.enterBackground()
        room.settle()
        for radio in radios { radio.isAsleep = true }
        room.changed()
        room.settle()
    }

    /// The links iOS had to let go of while the app slept.
    func loseLinks() {
        for radio in radios { radio.dropLinks() }
        room.settle()
    }

    func switchBack() {
        for radio in radios { radio.isAsleep = false }
        host?.returnToForeground()
        client?.returnToForeground()
        room.settle()
    }

    /// The app is closed for good (swiped away, crashed, out of battery), after going to the background as iOS has it.
    func close() {
        switchAway()
        room.kill(name)
        room.settle()
    }

    /// Opens the app again after `close()` and taps "Rejoin". False when nothing is offered, or found.
    func reopenAndRejoin() -> Bool {
        launch()
        guard let record = model.rejoinOffer else { return false }
        return join(rejoining: record)
    }
}
