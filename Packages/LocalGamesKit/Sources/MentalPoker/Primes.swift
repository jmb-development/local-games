import Foundation

/// The multiplicative group Z_p* for a safe prime p = 2q + 1, used for SRA commutative encryption.
///
/// ## Why short exponents are acceptable
/// SRA keys `e` are random `exponentBits`-bit (256 for the production group) odd values coprime with p − 1;
/// only the decryption exponent `d = e⁻¹ mod (p − 1)` is full size. Every card plaintext lives in the
/// order-q subgroup of quadratic residues (see `CardEncoding`), and q is prime, so there is no small subgroup to
/// run Pohlig–Hellman in. The best known attack on a short exponent is then Pollard's kangaroo/lambda method at
/// about 2^(256/2) = 2^128 steps, far above the ~2^80 cost of a general 1024-bit discrete log by the number
/// field sieve, which is the real security ceiling of this group. (Hiding cards relies on DDH with short
/// exponents, which Koshiba–Kurosawa reduce to DDH plus the short-exponent DL assumption.) Keys live for one
/// hand of a party game and are published when it ends, so 1024-bit / 256-bit-exponent security is ample, and
/// short encryption exponents make each player's shuffle round about 4× faster.
public struct MentalPokerGroup: Codable, Hashable, Sendable {
    /// Human-readable name, e.g. "oakley-1024".
    public let name: String
    /// The safe prime modulus.
    public let p: BigUInt
    /// Bit length of freshly generated encryption exponents.
    public let exponentBits: Int

    /// Creates a group. `p` must be a safe prime (not checked here; see `isProbablePrime`) larger than 2^16,
    /// and `exponentBits` at least 16.
    public init(name: String, p: BigUInt, exponentBits: Int) {
        precondition(p.bitWidth > 16, "modulus too small to encode cards")
        self.name = name
        self.p = p
        self.exponentBits = max(16, min(exponentBits, p.bitWidth - 2))
    }

    /// p − 1, the exponent modulus.
    public var pMinusOne: BigUInt { p - 1 }

    /// q = (p − 1) / 2, the (prime) order of the quadratic-residue subgroup.
    public var q: BigUInt { p >> 1 }

    /// Number of bytes needed to hold any element (used for fixed-width serialisation in commitments).
    public var elementByteCount: Int { (p.bitWidth + 7) / 8 }

    /// RFC 2409 "Oakley Group 2": the 1024-bit MODP safe prime, with 256-bit encryption exponents.
    /// This is the production group.
    public static let oakley1024 = MentalPokerGroup(
        name: "oakley-1024",
        p: BigUInt(hex: """
            FFFFFFFF FFFFFFFF C90FDAA2 2168C234 C4C6628B 80DC1CD1 29024E08 8A67CC74 020BBEA6 3B139B22
            514A0879 8E3404DD EF9519B3 CD3A431B 302B0A6D F25F1437 4FE1356D 6D51C245 E485B576 625E7EC6
            F44C42E9 A637ED6B 0BFF5CB6 F406B7ED EE386BFB 5A899FA5 AE9F2411 7C4B1FE6 49286651 ECE65381
            FFFFFFFF FFFFFFFF
            """)!,
        exponentBits: 256)

    /// A 128-bit safe prime (generated with Python, verified by Miller–Rabin in the tests).
    /// **Testing only** — offers no security, but makes full protocol runs take milliseconds.
    public static let testing128 = MentalPokerGroup(
        name: "testing-128",
        p: BigUInt(hex: "9943c564bfd96e69b235314bcd1a3643")!,
        exponentBits: 126)

    /// The built-in group with modulus `p`, if any (`oakley1024` or `testing128`).
    public static func builtIn(p: BigUInt) -> MentalPokerGroup? {
        [MentalPokerGroup.oakley1024, .testing128].first { $0.p == p }
    }

    /// Draws a random encryption exponent: `exponentBits` bits, top and bottom bits set, coprime with p − 1.
    public func randomExponent<R: RandomNumberGenerator>(using rng: inout R) -> BigUInt {
        let pm1 = pMinusOne
        while true {
            var e = BigUInt(randomBits: exponentBits, using: &rng)
            e = e | (BigUInt(1) << (exponentBits - 1)) | 1
            if e < pm1 && BigUInt.gcd(e, pm1) == 1 { return e }
        }
    }

    /// Whether `x` is a quadratic residue mod p. Zero is not. Uses the Jacobi symbol, which equals the Legendre
    /// symbol (and Euler's criterion x^q ≡ 1) for prime p, at the cost of a gcd instead of a full exponentiation.
    public func isQuadraticResidue(_ x: BigUInt) -> Bool {
        BigUInt.jacobi(x, p) == 1
    }

    /// Whether `x` is a valid group element for the protocol (1 < x < p).
    public func isElement(_ x: BigUInt) -> Bool { x > 1 && x < p }
}

extension MentalPokerGroup {
    /// Decodes and re-validates a group (a view from another device must not be able to crash this one):
    /// p must be odd and wider than 16 bits, and `exponentBits` is clamped exactly as `init` does.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let p = try c.decode(BigUInt.self, forKey: .p)
        guard p.bitWidth > 16, !p.isEven else {
            throw DecodingError.dataCorruptedError(forKey: .p, in: c, debugDescription: "Invalid group modulus")
        }
        self.init(name: try c.decode(String.self, forKey: .name), p: p,
                  exponentBits: try c.decode(Int.self, forKey: .exponentBits))
    }
}

extension BigUInt {
    /// Bitwise OR.
    public static func | (a: BigUInt, b: BigUInt) -> BigUInt {
        var r = [UInt64](repeating: 0, count: max(a.limbs.count, b.limbs.count))
        for i in 0..<r.count {
            r[i] = (i < a.limbs.count ? a.limbs[i] : 0) | (i < b.limbs.count ? b.limbs[i] : 0)
        }
        return BigUInt(limbs: r)
    }

    /// The Jacobi symbol (a | n) for odd n > 0: 1, −1, or 0 when gcd(a, n) > 1. Binary algorithm (no
    /// exponentiation), so checking a whole 1024-bit deck costs milliseconds.
    static func jacobi(_ a: BigUInt, _ n: BigUInt) -> Int {
        precondition(!n.isEven, "Jacobi symbol needs an odd modulus")
        var a = a % n, n = n, result = 1
        while !a.isZero {
            let zeros = a.trailingZeroBitCount
            a >>= zeros
            let n8 = (n.limbs.first ?? 0) & 7
            if zeros & 1 == 1, n8 == 3 || n8 == 5 { result = -result }
            if (a.limbs.first ?? 0) & 3 == 3, n8 & 3 == 3 { result = -result }
            (a, n) = (n % a, a)
        }
        return n.limbs == [1] ? result : 0
    }

    /// Number of trailing zero bits (0 for zero).
    var trailingZeroBitCount: Int {
        for (i, limb) in limbs.enumerated() where limb != 0 { return i * 64 + limb.trailingZeroBitCount }
        return 0
    }

    private static let smallPrimes: [UInt64] = [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59, 61,
                                                67, 71, 73, 79, 83, 89, 97, 101, 103, 107, 109, 113]

    /// Miller–Rabin probabilistic primality test with `rounds` random bases (error ≤ 4^-rounds), after trial
    /// division by small primes.
    public func isProbablePrime<R: RandomNumberGenerator>(rounds: Int = 20, using rng: inout R) -> Bool {
        if self < 2 { return false }
        for sp in BigUInt.smallPrimes {
            let spb = BigUInt(sp)
            if self == spb { return true }
            if (self % spb).isZero { return false }
        }
        let nm1 = self - 1
        var d = nm1
        var s = 0
        while d.isEven { d >>= 1; s += 1 }
        let three: BigUInt = 3
        for _ in 0..<rounds {
            let a = BigUInt.random(below: self - three, using: &rng) + 2   // a in [2, n - 2]
            var x = a.modPow(d, self)
            if x == 1 || x == nm1 { continue }
            var witness = true
            for _ in 0..<max(0, s - 1) {
                x = (x * x) % self
                if x == nm1 { witness = false; break }
            }
            if witness { return false }
        }
        return true
    }

    /// Miller–Rabin using the system's secure generator.
    public func isProbablePrime(rounds: Int = 20) -> Bool {
        var rng = SystemRandomNumberGenerator()
        return isProbablePrime(rounds: rounds, using: &rng)
    }
}
