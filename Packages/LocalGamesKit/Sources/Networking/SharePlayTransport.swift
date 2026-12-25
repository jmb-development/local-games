import Foundation
import Observation

/// Constants for playing over SharePlay (FaceTime, Messages and other SharePlay-capable calls). Available on every
/// platform so the framing, sequencing and host election in `SharePlayTransport` are unit-tested without the
/// GroupActivities framework.
public enum SharePlayService {
    /// `GroupActivity.activityIdentifier` of `PlayTogetherActivity`. Never change it: phones on different builds
    /// would no longer see each other's activity.
    public static let activityIdentifier = "com.jmb.ktg.play-together"
    /// Largest payload carried by one reliable frame. Bigger messages (a Hold'em view with its encrypted deck,
    /// a Chess view with its move history) are split into chunks of this size and joined on arrival.
    /// GroupSessionMessenger does not document a hard limit; Apple's guidance is to keep messages small, and
    /// 32 KB is comfortably below every limit reported for it.
    public static let maxReliableChunk = 32 * 1024
    /// Largest message sent on the unreliable channel. A bigger one goes reliably instead (it still arrives,
    /// just with head-of-line blocking), and an unreliable send the framework refuses lowers the limit.
    public static let defaultUnreliableLimit = 2 * 1024
    /// The unreliable limit never drops below this.
    public static let minUnreliableLimit = 512
    /// Successful unreliable sends in a row (about 10 s of Racing snapshots) before a lowered limit creeps back up.
    static let unreliableRecoveryRun = 300
    /// How long a gap in the reliable sequence (a frame lost when a phone joined or the link blipped) may hold
    /// later frames back before they are delivered anyway.
    public static let gapTimeout: TimeInterval = 1.5
    /// Most frames buffered behind a gap per sender; beyond this the gap is skipped at once.
    static let maxPendingFrames = 2048
    /// `stopAfterFlushing()`: how long queued messages get before the transport leaves (or ends) the SharePlay
    /// session. Messages relay over the internet, so this is longer than the Multipeer flush.
    static let flushDelay: Duration = .milliseconds(700)
    /// Name used for remote peers whose name is not known to the transport (the session learns real names from
    /// `hello`).
    static let guestName = "Player"
}

/// Something that happened on a SharePlay group session. Delivered on the main actor, in order.
public enum SharePlayChannelEvent: Hashable, Sendable {
    /// The set of participants who joined the session (this device included) changed.
    case participantsChanged(Set<UUID>)
    /// A message arrived from `from`.
    case message(Data, from: UUID)
    /// The group session ended (someone ended SharePlay, the call ended, or this device left). `reason` is for
    /// logs.
    case ended(reason: String?)
}

/// The slice of a GroupActivities `GroupSession` + `GroupSessionMessenger`s that `SharePlayTransport` uses.
/// The real one (`GroupSessionChannel`) is a thin wrapper on iOS; tests use an in-memory fake, so everything
/// above it (framing, ordering, chunking, host election, peer mapping) is tested with `swift test`.
@MainActor
public protocol SharePlayChannel: AnyObject {
    /// This device's participant id in the session.
    var localParticipant: UUID { get }
    /// Participants currently in the session (this device included once joined).
    var activeParticipants: Set<UUID> { get }
    /// Event sink. Set before `join()`.
    var onEvent: ((SharePlayChannelEvent) -> Void)? { get set }
    /// Starts receiving and joins the session. Idempotent.
    func join()
    /// Sends `data` to `participants` on the reliable or the unreliable messenger. `completion` runs on the
    /// main actor with the framework's error, if any.
    func send(_ data: Data, to participants: Set<UUID>, reliable: Bool, completion: @escaping @MainActor (Error?) -> Void)
    /// Leaves the session; everyone else stays in it.
    func leave()
    /// Ends the session for everyone.
    func end()
}

// MARK: - Framing

/// One message on the wire inside a SharePlay session. A small binary header (no JSON, no base64), so a
/// real-time snapshot costs only a few bytes more than over MultipeerConnectivity.
///
///     [0xA1 format][kind] ...
///     kind 1 reliable:     [epoch u32][seq u32][flags u8: 1 first chunk, 2 last chunk][payload]
///     kind 2 unreliable:   [payload]
///     kind 3 hostAnnounce: [token 16 bytes][link u32]
///     kind 4 hostQuery:    [token 16 bytes]
///     kind 5 hostClaim:    [token 16 bytes][link u32][term u32][firm u8]
enum SharePlayFrame: Hashable, Sendable {
    /// Part (or all) of a reliable message. `seq` counts frames per sender and destination; `epoch` is new for
    /// every link (each connect, and every app launch), so a reconnect starts a fresh sequence and stale frames
    /// from the old link can be told apart.
    case reliable(epoch: UInt32, seq: UInt32, first: Bool, last: Bool, payload: Data)
    /// A whole unreliable message (may be lost or reordered).
    case unreliable(Data)
    /// Host to participants: "I host the game with this token." `link` is the epoch the host sends to that
    /// participant on; a client already connected that hears a new `link` knows the host saw it drop and come
    /// back (when the client itself did not), and relinks so its session says hello again.
    case hostAnnounce(token: UUID, link: UInt32)
    /// Participant to everyone: "Who hosts the game with this token?"
    case hostQuery(token: UUID)
    /// `hostAnnounce` with the host's claim to the game (`HostClaim`), so everyone agrees when the game moves to
    /// another phone. A game's first host sends both; 1.0 knows only `hostAnnounce` and ignores this.
    case hostClaim(token: UUID, link: UInt32, term: UInt32, firm: Bool)

    static let format: UInt8 = 0xA1
    /// Bytes `encode` adds in front of a reliable payload.
    static let reliableHeaderSize = 2 + 4 + 4 + 1
    /// Bytes `encode` adds in front of an unreliable payload.
    static let unreliableHeaderSize = 2

    func encode() -> Data {
        var out = Data([Self.format])
        switch self {
        case let .reliable(epoch, seq, first, last, payload):
            out.reserveCapacity(Self.reliableHeaderSize + payload.count)
            out.append(1)
            out.appendBigEndian(epoch)
            out.appendBigEndian(seq)
            out.append((first ? 1 : 0) | (last ? 2 : 0))
            out.append(payload)
        case let .unreliable(payload):
            out.reserveCapacity(Self.unreliableHeaderSize + payload.count)
            out.append(2)
            out.append(payload)
        case let .hostAnnounce(token, link):
            out.append(3)
            out.append(token.data)
            out.appendBigEndian(link)
        case let .hostQuery(token):
            out.append(4)
            out.append(token.data)
        case let .hostClaim(token, link, term, firm):
            out.append(5)
            out.append(token.data)
            out.appendBigEndian(link)
            out.appendBigEndian(term)
            out.append(firm ? 1 : 0)
        }
        return out
    }

    /// Parses a frame; `nil` for anything malformed or from an unknown format.
    static func decode(_ data: Data) -> SharePlayFrame? {
        let bytes = [UInt8](data.prefix(reliableHeaderSize))
        guard bytes.count >= 2, bytes[0] == format else { return nil }
        let start = data.startIndex
        switch bytes[1] {
        case 1:
            guard bytes.count == reliableHeaderSize else { return nil }
            let epoch = UInt32(bigEndian: bytes, at: 2)
            let seq = UInt32(bigEndian: bytes, at: 6)
            let flags = bytes[10]
            return .reliable(epoch: epoch, seq: seq, first: flags & 1 != 0, last: flags & 2 != 0,
                             payload: Data(data[(start + reliableHeaderSize)...]))
        case 2:
            return .unreliable(Data(data[(start + 2)...]))
        case 3:
            guard data.count == 22 else { return nil }
            let token = UUID(data: Data(data[(start + 2)..<(start + 18)]))
            let tail = [UInt8](data[(start + 18)...])
            return .hostAnnounce(token: token, link: UInt32(bigEndian: tail, at: 0))
        case 4:
            guard data.count == 18 else { return nil }
            return .hostQuery(token: UUID(data: Data(data[(start + 2)...])))
        case 5:
            guard data.count == 27 else { return nil }
            let tail = [UInt8](data[(start + 18)...])
            return .hostClaim(token: UUID(data: Data(data[(start + 2)..<(start + 18)])),
                              link: UInt32(bigEndian: tail, at: 0), term: UInt32(bigEndian: tail, at: 4), firm: tail[8] != 0)
        default:
            return nil
        }
    }

    /// Splits `payload` into reliable frames of at most `chunk` payload bytes, numbered from `seq`.
    static func reliableFrames(_ payload: Data, epoch: UInt32, firstSeq seq: UInt32, chunk: Int) -> [SharePlayFrame] {
        let size = max(1, chunk)
        guard payload.count > size else {
            return [.reliable(epoch: epoch, seq: seq, first: true, last: true, payload: payload)]
        }
        var frames: [SharePlayFrame] = []
        var offset = payload.startIndex
        var n = seq
        while offset < payload.endIndex {
            let end = min(offset + size, payload.endIndex)
            frames.append(.reliable(epoch: epoch, seq: n, first: offset == payload.startIndex, last: end == payload.endIndex,
                                    payload: Data(payload[offset..<end])))
            offset = end
            n &+= 1
        }
        return frames
    }
}

/// Puts one sender's reliable frames back in order and joins chunks into messages.
///
/// GroupSessionMessenger retries reliable messages but does not promise their order, and a phone that joins
/// late can miss the first frames sent to it. Frames are delivered strictly by `seq`; frames behind a gap wait
/// up to `gapTimeout`, after which the gap is skipped (from the next message start) rather than stalling the
/// game forever. A new `epoch` (a new link: the sender reconnected or its app restarted) starts over; frames from
/// an epoch already replaced are stale and dropped.
struct SharePlayInbox {
    private(set) var epoch: UInt32?
    private var retired: Set<UInt32> = []
    private(set) var expected: UInt32 = 0
    private var pending: [UInt32: (first: Bool, last: Bool, payload: Data)] = [:]
    private var partial: Data?
    /// When the oldest still-waiting frame arrived behind a gap.
    private(set) var stalledSince: TimeInterval?

    /// Frames held back behind a gap.
    var pendingCount: Int { pending.count }

    /// Accepts a frame and returns the messages it completed, in order.
    mutating func receive(epoch e: UInt32, seq: UInt32, first: Bool, last: Bool, payload: Data,
                          now: TimeInterval) -> [Data] {
        if epoch != e {
            guard !retired.contains(e) else { return [] }
            reset()
            epoch = e
        }
        guard seq >= expected, pending[seq] == nil else { return [] }   // duplicate
        pending[seq] = (first, last, payload)
        var out = drain()
        if pending.isEmpty {
            stalledSince = nil
        } else {
            if stalledSince == nil { stalledSince = now }
            if pending.count > SharePlayService.maxPendingFrames { out += skipGap(now: now) }
        }
        return out
    }

    /// Forgets the current link (its epoch becomes stale) but remembers which epochs are stale. Only for the whole
    /// session going away: a single participant dropping must not retire its epoch, because the other side may not
    /// have seen the drop and keep sending on it (an epoch retires when a newer one arrives from that sender).
    mutating func reset() {
        var fresh = SharePlayInbox()
        fresh.retired = retired
        if let epoch { fresh.retired.insert(epoch) }
        if fresh.retired.count > 64, let any = fresh.retired.first { fresh.retired.remove(any) }
        self = fresh
    }

    /// If frames have waited behind a gap for `timeout`, skips that gap and returns what it releases. A further
    /// gap behind it gets its own full timeout.
    mutating func flushIfStalled(now: TimeInterval, timeout: TimeInterval = SharePlayService.gapTimeout) -> [Data] {
        guard let since = stalledSince, now - since >= timeout else { return [] }
        return skipGap(now: now)
    }

    private mutating func skipGap(now: TimeInterval) -> [Data] {
        partial = nil
        // Resume at the next message start: chunks from the middle of a message can't be decoded.
        while let next = pending.keys.min() {
            expected = next
            if pending[next]?.first == true { break }
            pending[next] = nil
            expected = next &+ 1
        }
        let out = drain()
        stalledSince = pending.isEmpty ? nil : now
        return out
    }

    private mutating func drain() -> [Data] {
        var out: [Data] = []
        while let frame = pending.removeValue(forKey: expected) {
            expected &+= 1
            if frame.first { partial = Data() }
            guard partial != nil else { continue }       // tail of a message whose start was skipped
            partial!.append(frame.payload)
            if frame.last, let whole = partial {
                out.append(whole)
                partial = nil
            }
        }
        if pending.isEmpty { stalledSince = nil }
        return out
    }
}

// MARK: - Transport

/// Plays over SharePlay: a `Transport` on a GroupActivities group session, so the host-authoritative
/// `HostSession` / `ClientSession` run unchanged on a FaceTime (or Messages) call instead of the local radio.
///
/// - Host election: the activity carries a random `hostToken` made by the phone that started it. That phone
///   runs the `.host` role; it answers every `hostQuery` for its token with `hostAnnounce`, and announces itself
///   to each participant that joins. Every other phone runs `.client`: it asks who hosts, and the participant
///   that announces the matching token becomes its one connected peer.
/// - Host takeover (`HostTakeover`): the stand-in's transport turns into the host's (`becomeHost()`) and announces a
///   higher claim; everyone else switches to it once their old host is gone or its claim is beaten. A host that hears a
///   higher claim is told (`onRival`) and turns into a client (`becomeClient()`). The group session itself goes on.
/// - Peers: a participant maps to `PeerID("<name>#<participant UUID>")`. The host's name comes from the activity,
///   so its `PeerID` is identical on every phone; other phones are `Player#<uuid>` until their `hello` names them.
///   The host sees every other participant as connected; a client sees only the host.
/// - Joining late: a participant appears in `activeParticipants` → `.peerConnected` on the host, which
///   announces itself; the client says hello and the session puts them in the lobby (or the next match).
///   Leaving: they disappear → `.peerDisconnected` (the session's reconnect grace applies).
/// - Reliable messages are numbered per destination and reordered on arrival (`SharePlayInbox`); large ones are
///   chunked (`SharePlayService.maxReliableChunk`). Unreliable messages use the unreliable messenger when they
///   fit `unreliableLimit`, otherwise they go reliably.
/// - `stop()` on the host ends SharePlay for everyone (like a host leaving a nearby game); on a client it just
///   leaves. If the group session ends by itself (call over, SharePlay ended from the system UI), every peer
///   disconnects and `onEnded` fires.
///
/// Messages relay through Apple's servers, so round trips are typically 50–150 ms instead of a few ms on local
/// Wi-Fi: fine for turn-based games, and Racing stays playable thanks to client-side prediction.
@MainActor
@Observable
public final class SharePlayTransport: Transport {
    /// Which side of the game this device is.
    public enum Role: Hashable, Sendable {
        /// This phone started the activity and runs `HostSession`.
        case host
        /// Another participant; runs `ClientSession` against the host.
        case client
    }

    /// This device's peer: `"<displayName>#<participant uuid>"`.
    public let localPeer: PeerID
    /// Host or client. Changes only when the game moves to another host (`becomeHost()`, `becomeClient()`).
    public private(set) var role: Role
    /// Host role: this phone's claim, announced to everyone.
    @ObservationIgnored public var claim: HostClaim? {
        didSet { if claim != oldValue, isRunning, role == .host { announceToEveryone() } }
    }
    @ObservationIgnored public var onRival: ((HostClaim) -> Void)?
    /// Host role: the game goes on under another host, so `stop()` leaves the group session instead of ending it, and
    /// until then this phone no longer says it hosts.
    @ObservationIgnored private var gameGoesOn = false
    /// The activity's host token.
    public let hostToken: UUID
    /// The host's name, from the activity.
    public let hostName: String
    /// Connected peers in connection order (a client sees only the host).
    public private(set) var connectedPeers: [PeerID] = []
    /// Client role: the host's peer once it has announced itself.
    public private(set) var hostPeer: PeerID?
    /// True between `start()` and `stop()` (or the group session ending).
    public private(set) var isRunning = false
    /// True once the group session ended by itself (not by `stop()`).
    public private(set) var sessionEnded = false
    /// Messages above this many bytes go reliably even when sent `.unreliable`. A refused send lowers it; a long
    /// run of successful sends raises it back toward the default, so a few transient failures on a flaky call
    /// don't push Racing snapshots onto the ordered channel for good.
    public private(set) var unreliableLimit = SharePlayService.defaultUnreliableLimit
    /// Successful unreliable sends since the limit last changed.
    @ObservationIgnored private var unreliableSuccesses = 0
    /// Event sink, called on the main actor.
    @ObservationIgnored public var onEvent: ((TransportEvent) -> Void)?
    /// Called once when the group session ends by itself (not after `stop()`).
    @ObservationIgnored public var onEnded: (() -> Void)?
    /// Seconds clock for gap timeouts (tests replace it).
    @ObservationIgnored var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    @ObservationIgnored private let channel: any SharePlayChannel
    @ObservationIgnored private let local: UUID
    @ObservationIgnored private let baseEpoch: UInt32
    @ObservationIgnored private var linkCount: UInt32 = 0
    @ObservationIgnored private var epochOf: [UUID: UInt32] = [:]
    @ObservationIgnored private var peerOf: [UUID: PeerID] = [:]
    @ObservationIgnored private var participantOf: [PeerID: UUID] = [:]
    @ObservationIgnored private var nextSeq: [UUID: UInt32] = [:]
    @ObservationIgnored private var inboxes: [UUID: SharePlayInbox] = [:]
    @ObservationIgnored private var hostParticipant: UUID?
    /// Client role: the host's last claim. Not firm while the host is known to be away (`giveUp(on:)`).
    @ObservationIgnored private var hostClaim: HostClaim?
    /// Client role: the link epoch in the host's last announcement.
    @ObservationIgnored private var announcedLink: UInt32?
    @ObservationIgnored private var queried: Set<UUID> = []
    @ObservationIgnored private var gapTask: Task<Void, Never>?
    @ObservationIgnored private var flushTask: Task<Void, Never>?

    /// Creates a transport on `channel` (not joined until `start()`).
    /// - Parameters:
    ///   - displayName: this player's name, used in `localPeer`.
    ///   - hostToken: the activity's token; `role` is `.host` on the phone that made it.
    ///   - hostName: the activity's host name (names the host's peer on every phone).
    ///   - epoch: base of the per-link sequence identities (each link gets the next one); random unless given.
    public init(channel: any SharePlayChannel, role: Role, displayName: String, hostToken: UUID, hostName: String,
                epoch: UInt32? = nil) {
        self.channel = channel
        self.role = role
        self.hostToken = hostToken
        self.hostName = Self.cleanName(hostName)
        self.local = channel.localParticipant
        self.baseEpoch = epoch ?? UInt32.random(in: .min ... .max)
        let name = role == .host ? Self.cleanName(hostName) : Self.cleanName(displayName)
        self.localPeer = Self.peer(name: name, participant: channel.localParticipant)
    }

    /// Names in a `PeerID` lose `#` (it separates the suffix) and are never empty.
    private static func cleanName(_ name: String) -> String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines).filter { $0 != "#" }
        return cleaned.isEmpty ? SharePlayService.guestName : cleaned
    }

    static func peer(name: String, participant: UUID) -> PeerID {
        PeerID("\(name)#\(participant.uuidString.lowercased())")
    }

    // MARK: Lifecycle

    /// Joins the group session and starts host election. Idempotent.
    public func start() {
        guard !isRunning, !sessionEnded else { return }
        isRunning = true
        channel.onEvent = { [weak self] event in self?.handle(event) }
        channel.join()
        participantsChanged(channel.activeParticipants)
    }

    /// Leaves the group session at once; on the host this ends SharePlay for everyone. Every connected peer is
    /// reported as disconnected. Idempotent.
    public func stop() {
        guard isRunning else { return }
        isRunning = false
        gapTask?.cancel()
        gapTask = nil
        flushTask?.cancel()
        flushTask = nil
        channel.onEvent = nil
        switch role {
        case .host where !gameGoesOn: channel.end()
        case .host, .client: channel.leave()
        }
        disconnectAll()
    }

    // MARK: Passing the host on

    public var followsGame: Bool { role == .client }
    public func keepGameGoing() { gameGoesOn = true }

    /// Tells everyone this phone's claim (again): a host with a higher one answers with its own.
    public func watchForRivals(_ watch: Bool) {
        if watch, isRunning, role == .host { announceToEveryone() }
    }

    /// The stand-in goes on as the host, in the same group session. Give the transport to a `HostSession` next, whose
    /// `start()` connects everyone.
    public func becomeHost() { change(to: .host) }

    /// Another phone hosts the game now: this one goes on as a client. Give the transport to a `ClientSession` next.
    public func becomeClient() { change(to: .client) }

    private func change(to newRole: Role) {
        guard isRunning, role != newRole else { return }
        role = newRole
        gameGoesOn = false
        isRunning = false   // until `start()`, which leaves the group session as it is
        flushTask?.cancel()
        flushTask = nil
        connectedPeers = []
        nextSeq = [:]
        // The inboxes stay: a phone that saw nothing of this change goes on sending on the same link.
        peerOf = [:]
        participantOf = [:]
        hostParticipant = nil
        hostClaim = nil
        hostPeer = nil
        announcedLink = nil
        queried = []
    }

    /// The link to `host` is dropped, and a phone that claims the game may take its place even though the old host is
    /// still on the call.
    public func giveUp(on host: PeerID) {
        guard role == .client, let participant = participantOf[host], participant == hostParticipant else { return }
        hostClaim?.isFirm = false
        disconnect(participant)
    }

    /// Gives queued messages (e.g. the host's "session ended") time to relay before stopping.
    public func stopAfterFlushing() {
        guard isRunning else { return }
        guard !connectedPeers.isEmpty else { return stop() }
        flushTask?.cancel()
        flushTask = Task { [self] in   // strong: the session may already have let go of this transport
            try? await Task.sleep(for: SharePlayService.flushDelay)
            stop()
        }
    }

    /// Client role: asks again who hosts; the host comes back by announcing itself when it rejoins.
    public func reconnect(to peer: PeerID) {
        guard role == .client, isRunning, !connectedPeers.contains(peer) else { return }
        queried = []
        queryHost(among: channel.activeParticipants)
    }

    // MARK: Sending

    /// Sends `data` to `peers`. Reliable messages are numbered and chunked; unreliable ones that don't fit
    /// `unreliableLimit` go reliably.
    public func send(_ data: Data, to peers: [PeerID], mode: SendMode) throws {
        guard isRunning else { throw TransportError.notStarted }
        var targets: [UUID] = []
        for peer in peers {
            guard connectedPeers.contains(peer), let p = participantOf[peer] else { throw TransportError.notConnected(peer) }
            targets.append(p)
        }
        guard !targets.isEmpty else { return }
        if mode == .unreliable, data.count + SharePlayFrame.unreliableHeaderSize <= unreliableLimit {
            let frame = SharePlayFrame.unreliable(data).encode()
            channel.send(frame, to: Set(targets), reliable: false) { [weak self] error in
                guard let self else { return }
                guard let error else { return self.unreliableSendSucceeded() }
                let nsError = error as NSError
                NetworkLog.log("shareplay: unreliable send of \(frame.count) bytes failed (\(nsError.domain) \(nsError.code)): \(error)")
                self.unreliableSuccesses = 0
                self.unreliableLimit = max(SharePlayService.minUnreliableLimit, min(self.unreliableLimit, frame.count) / 2)
            }
            return
        }
        for target in targets { sendReliable(data, to: target) }
    }

    /// After `SharePlayService.unreliableRecoveryRun` successes in a row, raises a lowered limit by a quarter
    /// (up to the default). If the framework really refuses that size, the next failure lowers it again.
    private func unreliableSendSucceeded() {
        guard unreliableLimit < SharePlayService.defaultUnreliableLimit else { return }
        unreliableSuccesses += 1
        guard unreliableSuccesses >= SharePlayService.unreliableRecoveryRun else { return }
        unreliableSuccesses = 0
        unreliableLimit = min(SharePlayService.defaultUnreliableLimit, unreliableLimit + unreliableLimit / 4)
    }

    private func sendReliable(_ data: Data, to target: UUID) {
        let first = nextSeq[target] ?? 0
        let frames = SharePlayFrame.reliableFrames(data, epoch: epochOf[target] ?? baseEpoch, firstSeq: first,
                                                   chunk: SharePlayService.maxReliableChunk)
        nextSeq[target] = first &+ UInt32(frames.count)
        for frame in frames {
            channel.send(frame.encode(), to: [target], reliable: true) { error in
                if let error { NetworkLog.log("shareplay: reliable send failed: \(error)") }
            }
        }
    }

    private func sendControl(_ frame: SharePlayFrame, to participants: Set<UUID>) {
        guard !participants.isEmpty else { return }
        channel.send(frame.encode(), to: participants, reliable: true) { error in
            if let error { NetworkLog.log("shareplay: control send failed: \(error)") }
        }
    }

    // MARK: Channel events

    private func handle(_ event: SharePlayChannelEvent) {
        guard isRunning else { return }
        switch event {
        case let .participantsChanged(set):
            participantsChanged(set)
        case let .message(data, from):
            received(data, from: from)
        case let .ended(reason):
            NetworkLog.log("shareplay: session ended: \(reason ?? "no reason")")
            isRunning = false
            sessionEnded = true
            gapTask?.cancel()
            flushTask?.cancel()
            channel.onEvent = nil
            disconnectAll()
            onEnded?()
        }
    }

    private func participantsChanged(_ all: Set<UUID>) {
        let others = all.subtracting([local])
        // Gone first, so a participant that left and came back is a fresh connection.
        for peer in connectedPeers {
            guard let p = participantOf[peer], !others.contains(p) else { continue }
            disconnect(p)
        }
        switch role {
        case .host:
            let fresh = others.filter { peerOf[$0].map { !connectedPeers.contains($0) } ?? true }
            for p in fresh.sorted(by: { $0.uuidString < $1.uuidString }) { connect(p) }
            for p in fresh { announce(to: p) }
            queryHost(among: fresh)   // this phone may be back in a game that has moved on
        case .client:
            if let host = hostParticipant {
                if others.contains(host), let peer = peerOf[host], !connectedPeers.contains(peer) { connect(host) }
            } else {
                queryHost(among: others)
            }
        }
    }

    /// Host: tells `participant` who hosts, with the link epoch this host sends to it on.
    private func announce(to participant: UUID) {
        guard !gameGoesOn, let link = epochOf[participant] else { return }
        let term = claim?.term ?? 0
        if term == 0 { sendControl(.hostAnnounce(token: hostToken, link: link), to: [participant]) }
        sendControl(.hostClaim(token: hostToken, link: link, term: UInt32(clamping: term), firm: claim?.isFirm ?? false),
                    to: [participant])
    }

    private func announceToEveryone() {
        for peer in connectedPeers { if let p = participantOf[peer] { announce(to: p) } }
    }

    private func queryHost(among participants: Set<UUID>) {
        let ask = participants.subtracting([local]).subtracting(queried)
        guard !ask.isEmpty else { return }
        queried.formUnion(ask)
        sendControl(.hostQuery(token: hostToken), to: ask)
    }

    private func received(_ data: Data, from source: UUID) {
        guard source != local, let frame = SharePlayFrame.decode(data) else {
            if source != local { NetworkLog.log("shareplay: malformed frame from \(source)") }
            return
        }
        switch frame {
        case let .hostQuery(token):
            guard role == .host, token == hostToken else { return }
            if !isConnected(source) { connect(source) }
            announce(to: source)
        case let .hostAnnounce(token, link):
            // The claim that follows says the rest; from 1.0 there is none, and this is all there is.
            guard role == .client, token == hostToken else { return }
            if let current = hostParticipant, current != source, channel.activeParticipants.contains(current) { return }
            followHost(source, link: link)
        case let .hostClaim(token, link, term, firm):
            guard token == hostToken else { return }
            let theirs = HostClaim(isFirm: firm, term: Int(term), peer: peerID(for: source))
            guard role == .client else {
                guard let claim, !gameGoesOn else { return }
                if theirs.outranks(claim) {
                    onRival?(theirs)
                } else {
                    if !isConnected(source) { connect(source) }
                    announce(to: source)   // so it gives way; the higher claim never answers back
                }
                return
            }
            if let current = hostParticipant, current != source, channel.activeParticipants.contains(current) {
                guard let known = hostClaim, theirs.outranks(known) else { return }
            }
            hostClaim = theirs
            followHost(source, link: link)
        case let .reliable(e, seq, first, last, payload):
            guard accepts(source) else { return }
            var inbox = inboxes[source] ?? SharePlayInbox()
            let messages = inbox.receive(epoch: e, seq: seq, first: first, last: last, payload: payload, now: now())
            inboxes[source] = inbox
            deliver(messages, from: source)
            if inbox.pendingCount > 0 { armGapTimer() }
        case let .unreliable(payload):
            guard accepts(source) else { return }
            deliver([payload], from: source)
        }
    }

    /// Client: `source` hosts the game, and sends to this phone on `link`.
    private func followHost(_ source: UUID, link: UInt32) {
        if let current = hostParticipant, current != source { disconnect(current) }
        hostParticipant = source
        if isConnected(source), let known = announcedLink, known != link {
            // The host saw this phone drop and come back, though this phone didn't: relink so the session says hello
            // again (the host forgot this peer when it dropped).
            disconnect(source)
        }
        announcedLink = link
        if !isConnected(source) { connect(source) }
    }

    /// Host: anyone in the session (connecting them if their message beat the participant update).
    /// Client: only the host.
    private func accepts(_ source: UUID) -> Bool {
        switch role {
        case .host:
            if !isConnected(source) { connect(source) }
            return true
        case .client:
            return source == hostParticipant && isConnected(source)
        }
    }

    private func deliver(_ messages: [Data], from source: UUID) {
        guard let peer = peerOf[source] else { return }
        for message in messages {
            guard isRunning, isConnected(source) else { return }
            onEvent?(.message(message, from: peer))
        }
    }

    private func armGapTimer() {
        guard gapTask == nil else { return }
        gapTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(SharePlayService.gapTimeout))
            guard !Task.isCancelled, let self else { return }
            self.gapTask = nil
            self.flushStalledFrames()
        }
    }

    /// Delivers frames that have waited behind a gap for `gapTimeout` (the timer calls this; tests call it).
    func flushStalledFrames() {
        guard isRunning else { return }
        var stillWaiting = false
        for source in inboxes.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard var inbox = inboxes[source] else { continue }
            let messages = inbox.flushIfStalled(now: now())
            inboxes[source] = inbox
            deliver(messages, from: source)
            if inbox.pendingCount > 0 { stillWaiting = true }
        }
        if stillWaiting { armGapTimer() }
    }

    // MARK: Peers

    private func isConnected(_ participant: UUID) -> Bool {
        guard let peer = peerOf[participant] else { return false }
        return connectedPeers.contains(peer)
    }

    private func peerID(for participant: UUID) -> PeerID {
        if let known = peerOf[participant] { return known }
        let name = role == .client && participant == hostParticipant ? hostName : SharePlayService.guestName
        let peer = Self.peer(name: name, participant: participant)
        peerOf[participant] = peer
        participantOf[peer] = participant
        return peer
    }

    private func connect(_ participant: UUID) {
        guard isRunning, participant != local else { return }
        let peer = peerID(for: participant)
        guard !connectedPeers.contains(peer) else { return }
        nextSeq[participant] = 0
        epochOf[participant] = baseEpoch &+ linkCount
        linkCount &+= 1
        connectedPeers.append(peer)
        if role == .client { hostPeer = peer }
        onEvent?(.peerConnected(peer))
    }

    private func disconnect(_ participant: UUID) {
        guard let peer = peerOf[participant], let index = connectedPeers.firstIndex(of: peer) else { return }
        connectedPeers.remove(at: index)
        nextSeq[participant] = nil
        if role == .client { queried.remove(participant) }
        onEvent?(.peerDisconnected(peer))
    }

    private func disconnectAll() {
        let gone = connectedPeers
        connectedPeers = []
        nextSeq = [:]
        for key in Array(inboxes.keys) { inboxes[key]?.reset() }
        for peer in gone { onEvent?(.peerDisconnected(peer)) }
    }
}

// MARK: - Byte helpers

private extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        append(contentsOf: [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)])
    }
}

private extension UInt32 {
    init(bigEndian bytes: [UInt8], at i: Int) {
        self = UInt32(bytes[i]) << 24 | UInt32(bytes[i + 1]) << 16 | UInt32(bytes[i + 2]) << 8 | UInt32(bytes[i + 3])
    }
}

extension UUID {
    /// The 16 raw bytes.
    var data: Data {
        withUnsafeBytes(of: uuid) { Data($0) }
    }

    /// Builds a UUID from 16 raw bytes (`data.count` must be 16).
    init(data: Data) {
        var raw: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        withUnsafeMutableBytes(of: &raw) { dst in
            for (i, b) in data.prefix(16).enumerated() { dst[i] = b }
        }
        self.init(uuid: raw)
    }
}
