import Foundation
import GameCore

/// Identity of a device on a `Transport`, stable for the lifetime of that transport.
///
/// `DirectLinkTransport` builds it from the device's display name plus a short random suffix
/// (e.g. `"Ava's iPhone#k3f9"`) so two phones with the same name never collide. It is distinct from
/// `PlayerID`: a player is bound to a peer by the host when that peer says `hello`.
public struct PeerID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    /// The underlying string, unique within a session.
    public let rawValue: String

    /// Creates a peer identifier from its raw string.
    public init(_ rawValue: String) { self.rawValue = rawValue }

    /// Decodes from a bare JSON string.
    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    /// Encodes as a bare JSON string.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    /// The raw string.
    public var description: String { rawValue }

    /// Orders peers by their raw string (used for deterministic iteration).
    public static func < (a: PeerID, b: PeerID) -> Bool { a.rawValue < b.rawValue }

    /// The part before the random `#suffix`, suitable for showing to people.
    public var displayName: String {
        guard let hash = rawValue.lastIndex(of: "#") else { return rawValue }
        return String(rawValue[..<hash])
    }

    /// Builds a peer ID from a human display name plus a random suffix of `suffixLength` characters.
    public static func make(displayName: String, suffixLength: Int = 4) -> PeerID {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyz23456789")
        let suffix = String((0..<max(1, suffixLength)).map { _ in alphabet.randomElement()! })
        return PeerID("\(displayName)#\(suffix)")
    }
}
