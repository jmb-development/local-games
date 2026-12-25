#if canImport(CryptoKit)
import CryptoKit
import Foundation
import GameCore

// Encryption for `DirectLinkTransport`, all of it Apple's CryptoKit. Each side makes a new X25519 key pair for every
// connection and sends the public half in its hello. From the two, both work out one ChaCha20-Poly1305 key per
// direction, and every later frame's payload is encrypted with its sender's key.
//
// What it does: nobody else on the Wi-Fi can read or change what the phones say to each other. What it doesn't: prove
// who the other phone is. A device that sat between two phones from their very first hello could pretend to be each to
// the other, as with 1.0's MultipeerConnectivity (encryption required, no identities). The hellos themselves are
// readable: the host's carries the name that Bonjour advertises anyway, a joining phone's only a random id.

/// Which end of a direct link this phone is.
public enum DirectLinkSide: Hashable, Sendable {
    /// The phone that connected.
    case client
    /// The phone that listened.
    case host
}

/// One phone's half of a link's key exchange: a key pair used for this link only, and the hello that carries it.
public struct DirectHandshake {
    private let privateKey = Curve25519.KeyAgreement.PrivateKey()
    /// The hello to send, exactly these bytes (both hellos go into the keys).
    public let hello: DirectFrame

    public init(peer: PeerID) {
        hello = DirectHello(peer: peer, key: privateKey.publicKey.rawRepresentation).frame
    }

    /// The encrypted channel this exchange leads to once the other side's hello is in. Throws if its key is no good.
    public func channel(as side: DirectLinkSide, theirs: DirectFrame) throws -> DirectSecureChannel {
        guard let other = DirectHello(theirs) else { throw DirectSecurityError.badHello }
        let publicKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: other.key)
        let secret = try privateKey.sharedSecretFromKeyAgreement(with: publicKey)
        // Both hellos, the client's first: change a byte of either on the way and the two ends get different keys.
        var transcript = SHA256()
        transcript.update(data: side == .client ? hello.payload : theirs.payload)
        transcript.update(data: side == .client ? theirs.payload : hello.payload)
        let salt = Data(transcript.finalize())
        func key(_ use: String) -> SymmetricKey {
            secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data(use.utf8), outputByteCount: 32)
        }
        let fromClient = key("ktg-direct client to host"), fromHost = key("ktg-direct host to client")
        return DirectSecureChannel(sendKey: side == .client ? fromClient : fromHost,
                                   receiveKey: side == .client ? fromHost : fromClient)
    }
}

/// A direct link could not be secured.
public enum DirectSecurityError: Error, Equatable, Sendable {
    /// The other side's hello was not a readable hello of this version.
    case badHello
    /// A frame arrived too short to be an encrypted one.
    case tooShort
}

/// Encrypts the frames one phone sends on a link and decrypts the ones it receives. TCP delivers in order, so each
/// side just counts frames: the count is the nonce, and a frame that was changed, dropped, repeated or moved doesn't
/// decrypt. After an error the link is no use any more; close it.
public struct DirectSecureChannel {
    /// Bytes encryption adds to a payload.
    public static let overhead = 16

    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sent: UInt64 = 0
    private var received: UInt64 = 0

    init(sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        self.sendKey = sendKey
        self.receiveKey = receiveKey
    }

    /// `frame` with its payload encrypted. Send the results in the order they were made.
    public mutating func seal(_ frame: DirectFrame) throws -> DirectFrame {
        let box = try ChaChaPoly.seal(frame.payload, using: sendKey, nonce: Self.nonce(sent),
                                      authenticating: Data([frame.kind.rawValue]))
        sent += 1
        return DirectFrame(frame.kind, box.ciphertext + box.tag)
    }

    /// The frame the other side sealed. Throws if it isn't the next one, unchanged.
    public mutating func open(_ frame: DirectFrame) throws -> DirectFrame {
        guard frame.payload.count >= Self.overhead else { throw DirectSecurityError.tooShort }
        let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(received),
                                           ciphertext: frame.payload.dropLast(Self.overhead),
                                           tag: frame.payload.suffix(Self.overhead))
        let payload = try ChaChaPoly.open(box, using: receiveKey, authenticating: Data([frame.kind.rawValue]))
        received += 1
        return DirectFrame(frame.kind, payload)
    }

    /// The 12-byte nonce for frame number `n`: four zeros, then `n` big-endian. Never repeats under one key.
    private static func nonce(_ n: UInt64) throws -> ChaChaPoly.Nonce {
        var bytes = Data(count: 4)
        withUnsafeBytes(of: n.bigEndian) { bytes.append(contentsOf: $0) }
        return try ChaChaPoly.Nonce(data: bytes)
    }
}
#endif
