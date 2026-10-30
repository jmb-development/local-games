import Foundation

/// Identifies one device on a `Transport` for the lifetime of that transport.
///
/// A `PeerID` is a transport-level identity (which radio link a message came from). It is distinct from the
/// game-level `PlayerID`, which a player chooses and sends in `WireMessage.hello`. `MultipeerTransport` builds
/// it from the device's display name plus a short random suffix (`"Ava#k3x9"`).
public struct PeerID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible, ExpressibleByStringLiteral {
    /// The underlying identifier string.
    public let rawValue: String

    /// Creates a peer identifier from a raw string.
    public init(_ rawValue: String) { self.rawValue = rawValue }

    /// Allows `let p: PeerID = "host"` in tests.
    public init(stringLiteral value: String) { self.rawValue = value }

    /// Decodes from a bare JSON string.
    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    /// Encodes as a bare JSON string.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    /// The raw value.
    public var description: String { rawValue }

    /// The human part of the identifier: everything before the last `#` (the random suffix), if any.
    public var displayName: String {
        guard let hash = rawValue.lastIndex(of: "#"), hash != rawValue.startIndex else { return rawValue }
        return String(rawValue[..<hash])
    }

    /// Orders peers by raw value.
    public static func < (a: PeerID, b: PeerID) -> Bool { a.rawValue < b.rawValue }
}
