import Foundation

/// An SRA (Shamir–Rivest–Adleman) commutative encryption key over a safe-prime group:
/// `encrypt(m) = m^e mod p`, `decrypt(c) = c^d mod p` with `e·d ≡ 1 (mod p − 1)`.
/// Encryptions under different keys commute: `E_a(E_b(m)) == E_b(E_a(m))`, which is what lets players
/// encrypt and strip layers in any order.
public struct SRAKey: Codable, Hashable, Sendable {
    /// Encryption exponent (short; see `MentalPokerGroup`).
    public let e: BigUInt
    /// Decryption exponent, e⁻¹ mod (p − 1).
    public let d: BigUInt
    /// The group modulus p.
    public let p: BigUInt

    /// Builds a key from an encryption exponent; nil when `e` is not invertible mod p − 1.
    public init?(e: BigUInt, group: MentalPokerGroup) {
        guard e > 1, let d = e.modInverse(group.pMinusOne) else { return nil }
        self.e = e
        self.d = d
        self.p = group.p
    }

    /// Generates a fresh random key. Use a cryptographically secure generator (`SystemRandomNumberGenerator`)
    /// in the app — never the host-seeded `GameRNG`.
    public static func generate<R: RandomNumberGenerator>(group: MentalPokerGroup, using rng: inout R) -> SRAKey {
        while true {
            if let key = SRAKey(e: group.randomExponent(using: &rng), group: group) { return key }
        }
    }

    /// m^e mod p.
    public func encrypt(_ m: BigUInt) -> BigUInt { m.modPow(e, p) }

    /// c^d mod p.
    public func decrypt(_ c: BigUInt) -> BigUInt { c.modPow(d, p) }
}
