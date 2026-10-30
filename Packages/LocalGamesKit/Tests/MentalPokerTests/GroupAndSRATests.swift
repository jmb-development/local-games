import XCTest
import Foundation
import MentalPoker

final class GroupTests: XCTestCase {
    func testOakleyGroupIsASafePrime() {
        var rng = TestRNG(seed: 1)
        let g = MentalPokerGroup.oakley1024
        XCTAssertEqual(g.p.bitWidth, 1024)
        XCTAssertEqual(g.p.description.prefix(16), "ffffffffffffffff")
        XCTAssertTrue(g.p.isProbablePrime(rounds: 3, using: &rng))
        XCTAssertTrue(g.q.isProbablePrime(rounds: 3, using: &rng))
        XCTAssertEqual(g.q * 2 + 1, g.p)
        XCTAssertEqual(g.elementByteCount, 128)
    }

    func testTestingGroupIsASafePrime() {
        var rng = TestRNG(seed: 2)
        let g = MentalPokerGroup.testing128
        XCTAssertEqual(g.p.bitWidth, 128)
        XCTAssertTrue(g.p.isProbablePrime(rounds: 20, using: &rng))
        XCTAssertTrue(g.q.isProbablePrime(rounds: 20, using: &rng))
    }

    func testMillerRabinRejectsComposites() {
        var rng = TestRNG(seed: 3)
        XCTAssertFalse(BigUInt(561).isProbablePrime(using: &rng))          // Carmichael
        XCTAssertFalse(BigUInt(1).isProbablePrime(using: &rng))
        XCTAssertTrue(BigUInt(2).isProbablePrime(using: &rng))
        XCTAssertTrue(BigUInt(UInt64(18446744073709551557)).isProbablePrime(using: &rng)) // largest 64-bit prime
        let p1 = BigUInt(hex: "9943c564bfd96e69b235314bcd1a3643")!
        XCTAssertFalse((p1 * p1).isProbablePrime(using: &rng))
    }

    func testRandomExponentsAreShortOddAndCoprime() {
        var rng = TestRNG(seed: 4)
        for g in [MentalPokerGroup.testing128, .oakley1024] {
            for _ in 0..<5 {
                let e = g.randomExponent(using: &rng)
                XCTAssertEqual(e.bitWidth, g.exponentBits)
                XCTAssertFalse(e.isEven)
                XCTAssertEqual(BigUInt.gcd(e, g.pMinusOne), 1)
            }
        }
        XCTAssertEqual(MentalPokerGroup.oakley1024.exponentBits, 256)
    }
}

final class SRATests: XCTestCase {
    func testCommutativityAndRoundTrip() {
        var rng = TestRNG(seed: 5)
        for g in [MentalPokerGroup.testing128, .oakley1024] {
            let a = SRAKey.generate(group: g, using: &rng), b = SRAKey.generate(group: g, using: &rng)
            XCTAssertEqual((a.e * a.d) % g.pMinusOne, 1)
            for card in [0, 17, 51] {
                let m = CardEncoding.encode(card, in: g)
                XCTAssertEqual(a.decrypt(a.encrypt(m)), m)
                XCTAssertEqual(a.encrypt(b.encrypt(m)), b.encrypt(a.encrypt(m)))
                // Layers can be stripped in either order.
                XCTAssertEqual(b.decrypt(a.decrypt(b.encrypt(a.encrypt(m)))), m)
                XCTAssertNotEqual(a.encrypt(m), m)
            }
        }
    }

    func testNonInvertibleExponentIsRejected() {
        XCTAssertNil(SRAKey(e: 2, group: .testing128))     // even: shares 2 with p - 1
        XCTAssertNil(SRAKey(e: 1, group: .testing128))
        XCTAssertNotNil(SRAKey(e: 65537, group: .testing128))
    }
}

final class CardEncodingTests: XCTestCase {
    func testInjectiveResiduesAndInverse() {
        for g in [MentalPokerGroup.testing128, .oakley1024] {
            let deck = CardEncoding.deck(cardCount: 52, in: g)
            XCTAssertEqual(Set(deck).count, 52)
            for (i, x) in deck.enumerated() {
                XCTAssertTrue(g.isQuadraticResidue(x), "card \(i) is not a residue")
                XCTAssertEqual(CardEncoding.decode(x, in: g), i)
            }
        }
    }

    func testDecodeRejectsNonCards() {
        let g = MentalPokerGroup.testing128
        XCTAssertNil(CardEncoding.decode(0, in: g))
        XCTAssertNil(CardEncoding.decode(1, in: g))
        XCTAssertNil(CardEncoding.decode(5, in: g))
        XCTAssertNil(CardEncoding.decode(4, in: g))                          // the old (i + 2)² encoding of card 0
        let card52 = CardEncoding.encode(52, in: g)
        XCTAssertNil(CardEncoding.decode(card52, in: g))                     // card 52 does not exist in 52 cards
        XCTAssertEqual(CardEncoding.decode(card52, in: g, cardCount: 53), 52)
        XCTAssertNil(CardEncoding.decode(card52, in: g, cardCount: 0))
        XCTAssertNil(CardEncoding.decode(g.p - 1, in: g))
        XCTAssertNil(CardEncoding.decode(CardEncoding.encode(0, in: g) + g.p, in: g))   // not reduced
    }

    /// The leak the residue encoding prevents: encryption preserves the Legendre symbol.
    func testEncryptionPreservesQuadraticResiduosity() {
        var rng = TestRNG(seed: 6)
        let g = MentalPokerGroup.testing128
        let key = SRAKey.generate(group: g, using: &rng)
        let nonResidue = g.p - 1                     // p ≡ 3 (mod 4), so −1 is a non-residue
        XCTAssertFalse(g.isQuadraticResidue(nonResidue))
        XCTAssertFalse(g.isQuadraticResidue(key.encrypt(nonResidue)))
        XCTAssertFalse(g.isQuadraticResidue(BigUInt(5)))              // 5 is a non-residue mod this p…
        XCTAssertFalse(g.isQuadraticResidue(key.encrypt(BigUInt(5))))  // …and so is its encryption
        XCTAssertTrue(g.isQuadraticResidue(key.encrypt(CardEncoding.encode(3, in: g)))) // …but encoded cards never are
    }
}
