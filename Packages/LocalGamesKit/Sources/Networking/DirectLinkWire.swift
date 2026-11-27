import Foundation
import GameCore

// The platform-independent half of `DirectLinkTransport` (Network.framework, phone to phone): the Bonjour service,
// the frames that carry `WireMessage` bytes over a TCP stream, and the hello each side sends first. Plain Swift, so
// it is tested on Linux.

/// Constants for the direct link (`DirectLinkTransport`).
public enum DirectLinkService {
    /// Bonjour service type: 1-15 lowercase letters, digits and hyphens. Different from MultipeerConnectivity's
    /// (`MultipeerService.serviceType`), so each transport only ever sees games on the same one.
    public static let serviceType = "ktg-direct"
    /// What the browser and listener use.
    public static let bonjourType = "_\(serviceType)._tcp"
    /// The entries the app's Info.plist must list under `NSBonjourServices` for this transport.
    public static let bonjourServices = [bonjourType]

    /// TXT record keys: the host's `PeerID`, its session name, and the hosted game's rejoin token.
    public static let peerKey = "peer"
    public static let sessionNameKey = MultipeerService.sessionNameKey
    public static let rejoinTokenKey = MultipeerService.rejoinTokenKey

    /// How long one connection attempt gets to finish the hello exchange before it is retried
    /// (`InviteRetryPolicy`). TCP over peer-to-peer Wi-Fi normally connects in well under a second.
    public static let attemptTimeout: TimeInterval = 10
    /// TCP's own connect timeout, a little under `attemptTimeout`.
    public static let tcpConnectTimeout = 8
    /// Keep-alive: probe after this many idle seconds, every `keepaliveInterval`, give up after `keepaliveCount`
    /// unanswered probes. A phone that walks away is noticed in about six seconds even when nothing is being sent.
    public static let keepaliveIdle = 2, keepaliveInterval = 1, keepaliveCount = 4
    /// A host drops an accepted connection that has not said hello in this long.
    public static let helloTimeout: TimeInterval = 10
    /// `stopAfterFlushing()`: how long queued messages get before the links close.
    public static let flushDelay: TimeInterval = 0.4
    /// How often a reconnecting client looks for its host again.
    public static let reconnectPollInterval: TimeInterval = 0.75
    /// `.unreliable` sends to one phone that may be in flight at once. Over TCP nothing is dropped by the network,
    /// so the sender drops instead: a real-time snapshot that would queue behind older ones is skipped, and the
    /// next one goes out fresh (what `.unreliable` promises the games).
    public static let maxUnreliableInFlight = 3
    /// Bonjour instance names are at most 63 UTF-8 bytes.
    static let maxInstanceNameBytes = 63
}

/// What a frame on a direct link carries.
public enum DirectFrameKind: UInt8, Sendable, CaseIterable {
    /// The first frame each side sends: a JSON `DirectHello`.
    case hello = 1
    /// One `WireMessage` (bytes the session layer gave `send`).
    case data = 2
    /// The sender is closing the link on purpose.
    case bye = 3
}

/// One message on a direct link.
public struct DirectFrame: Equatable, Sendable {
    public var kind: DirectFrameKind
    public var payload: Data

    public init(_ kind: DirectFrameKind, _ payload: Data = Data()) {
        self.kind = kind
        self.payload = payload
    }

    /// Header: one kind byte, then the payload length as a 4-byte big-endian integer.
    public static let headerSize = 5
    /// Largest payload accepted. Far above any view the games send (Hold'em's deck is a few tens of KB); a
    /// length beyond it means the stream is corrupt.
    public static let maxPayload = 16 << 20

    /// The frame's bytes on the wire.
    public var encoded: Data {
        var out = Data(capacity: Self.headerSize + payload.count)
        out.append(kind.rawValue)
        let n = UInt32(payload.count)
        out.append(contentsOf: [UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)])
        out.append(payload)
        return out
    }
}

/// A direct link's stream could not be read.
public enum DirectFrameError: Error, Equatable, Sendable {
    case unknownKind(UInt8)
    case tooLarge(Int)
}

/// Cuts a TCP byte stream back into frames. Bytes arrive in pieces of any size; feed each piece to `append`, which
/// returns every frame completed so far and keeps the rest.
public struct DirectFrameReader: Sendable {
    private var buffer = Data()

    public init() {}

    /// Bytes waiting for the rest of their frame.
    public var pendingBytes: Int { buffer.count }

    public mutating func append(_ bytes: Data) throws -> [DirectFrame] {
        buffer.append(bytes)
        var frames: [DirectFrame] = []
        while buffer.count >= DirectFrame.headerSize {
            let start = buffer.startIndex
            let rawKind = buffer[start]
            guard let kind = DirectFrameKind(rawValue: rawKind) else { throw DirectFrameError.unknownKind(rawKind) }
            var length = 0
            for k in 1...4 { length = length << 8 | Int(buffer[start + k]) }
            guard length <= DirectFrame.maxPayload else { throw DirectFrameError.tooLarge(length) }
            guard buffer.count >= DirectFrame.headerSize + length else { break }
            let body = buffer.index(start, offsetBy: DirectFrame.headerSize)
            let end = buffer.index(body, offsetBy: length)
            frames.append(DirectFrame(kind, Data(buffer[body..<end])))
            buffer = Data(buffer[end...])
        }
        return frames
    }
}

/// The first frame on a link, from each side: who is speaking. The host's answer tells the client it is in.
public struct DirectHello: Codable, Equatable, Sendable {
    /// Bumped if the framing ever changes; a phone that sees a version it does not know closes the link.
    public static let currentVersion = 1

    public var version: Int
    /// The sender's `PeerID.rawValue`.
    public var peer: String

    public init(peer: PeerID, version: Int = DirectHello.currentVersion) {
        self.version = version
        self.peer = peer.rawValue
    }

    public var peerID: PeerID { PeerID(peer) }

    public var frame: DirectFrame {
        DirectFrame(.hello, (try? JSONEncoder().encode(self)) ?? Data())
    }

    /// The hello in `frame`, or nil when it is not a readable hello of a version this build speaks.
    public init?(_ frame: DirectFrame) {
        guard frame.kind == .hello, let hello = try? JSONDecoder().decode(DirectHello.self, from: frame.payload),
              hello.version == Self.currentVersion, !hello.peer.isEmpty else { return nil }
        self = hello
    }
}

/// A host as advertised over Bonjour (TXT record), turned into a `DiscoveredHost`.
public enum DirectAdvert {
    /// The TXT entries a host advertises.
    public static func txt(peer: PeerID, sessionName: String, rejoinToken: String?) -> [String: String] {
        var txt = [DirectLinkService.peerKey: peer.rawValue,
                   DirectLinkService.sessionNameKey:
                       MultipeerService.clamp(sessionName, maxUTF8Bytes: MultipeerService.maxSessionNameBytes)]
        if let rejoinToken, rejoinToken.utf8.count <= MultipeerService.maxRejoinTokenBytes {
            txt[DirectLinkService.rejoinTokenKey] = rejoinToken
        }
        return txt
    }

    /// The host a TXT record describes, or nil when it names no peer (another app, or this phone's own game when
    /// `local` is given).
    public static func host(txt: [String: String], local: PeerID? = nil) -> DiscoveredHost? {
        guard let raw = txt[DirectLinkService.peerKey], !raw.isEmpty else { return nil }
        let peer = PeerID(raw)
        guard peer != local else { return nil }
        return DiscoveredHost(peer: peer, sessionName: txt[DirectLinkService.sessionNameKey] ?? peer.displayName,
                              rejoinToken: txt[DirectLinkService.rejoinTokenKey])
    }

    /// The Bonjour instance name for a host: its `PeerID`, cut to fit (the TXT record carries the full one).
    public static func instanceName(for peer: PeerID) -> String {
        MultipeerService.clamp(peer.rawValue, maxUTF8Bytes: DirectLinkService.maxInstanceNameBytes)
    }
}
