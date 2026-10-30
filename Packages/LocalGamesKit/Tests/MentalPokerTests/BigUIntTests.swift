import XCTest
import Foundation
import MentalPoker

/// Deterministic generator so failures reproduce.
struct TestRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private func big(_ s: Substring) -> BigUInt {
    guard let v = BigUInt(hex: String(s)) else { fatalError("bad vector hex \(s)") }
    return v
}

private func rows(_ table: String) -> [[Substring]] {
    table.split(separator: "\n").map { $0.split(separator: " ") }.filter { !$0.isEmpty }
}

final class BigUIntVectorTests: XCTestCase {
    func testBinaryOperationsAgainstPython() {
        let table = rows(BigUIntVectors.binary)
        XCTAssertGreaterThan(table.count, 300)
        for (line, r) in table.enumerated() {
            XCTAssertEqual(r.count, 9, "line \(line)")
            let a = big(r[0]), b = big(r[1])
            let cmp = Int(r[2])!
            XCTAssertEqual(a < b, cmp < 0, "cmp line \(line)")
            XCTAssertEqual(a == b, cmp == 0, "eq line \(line)")
            XCTAssertEqual(a + b, big(r[3]), "add line \(line)")
            if r[4] != "-" { XCTAssertEqual(a - b, big(r[4]), "sub line \(line)") }
            XCTAssertEqual(a * b, big(r[5]), "mul line \(line)")
            if r[6] != "-" {
                let (q, rem) = a.quotientAndRemainder(dividingBy: b)
                XCTAssertEqual(q, big(r[6]), "div line \(line): \(a) / \(b)")
                XCTAssertEqual(rem, big(r[7]), "mod line \(line)")
                XCTAssertEqual(a / b, q)
                XCTAssertEqual(a % b, rem)
            }
            XCTAssertEqual(BigUInt.gcd(a, b), big(r[8]), "gcd line \(line)")
        }
    }

    func testShiftsAgainstPython() {
        for (line, r) in rows(BigUIntVectors.shift).enumerated() {
            let a = big(r[0]), s = Int(r[1])!
            XCTAssertEqual(a << s, big(r[2]), "shl line \(line)")
            XCTAssertEqual(a >> s, big(r[3]), "shr line \(line)")
        }
    }

    func testModPowAgainstPython() {
        for (line, r) in rows(BigUIntVectors.modPow).enumerated() {
            XCTAssertEqual(big(r[0]).modPow(big(r[1]), big(r[2])), big(r[3]), "modpow line \(line)")
        }
    }

    func testModInverseAgainstPython() {
        var invertible = 0
        for (line, r) in rows(BigUIntVectors.inverse).enumerated() {
            let inv = big(r[0]).modInverse(big(r[1]))
            if r[2] == "-" {
                XCTAssertNil(inv, "inverse line \(line) should not exist")
            } else {
                invertible += 1
                XCTAssertEqual(inv, big(r[2]), "inverse line \(line)")
            }
        }
        XCTAssertGreaterThan(invertible, 30)
    }
}

final class BigUIntBehaviourTests: XCTestCase {
    func testEdgeCases() {
        let zero = BigUInt(), one: BigUInt = 1, max64 = BigUInt(UInt64.max)
        XCTAssertTrue(zero.isZero)
        XCTAssertTrue(zero.isEven)
        XCTAssertFalse(one.isEven)
        XCTAssertEqual(zero.bitWidth, 0)
        XCTAssertEqual(one.bitWidth, 1)
        XCTAssertEqual(max64.bitWidth, 64)
        XCTAssertEqual((max64 + 1).limbs, [0, 1])
        XCTAssertEqual((max64 + 1) - 1, max64)
        XCTAssertEqual(max64 - max64, zero)
        XCTAssertEqual(zero.description, "0")
        XCTAssertEqual((max64 + 1).description, "10000000000000000")
        XCTAssertEqual(BigUInt(limbs: [5, 0, 0]).limbs, [5])
        XCTAssertEqual((BigUInt(7) as BigUInt).quotientAndRemainder(dividingBy: 9).remainder, 7)
        XCTAssertEqual(zero.modPow(0, 7), 1)
        XCTAssertEqual(BigUInt(3).modPow(5, 1), 0)
        XCTAssertNil(BigUInt(4).modInverse(8))
        XCTAssertEqual(BigUInt(3).modInverse(7), 5)
        XCTAssertEqual((one << 200) >> 200, one)
        XCTAssertEqual(one >> 1, zero)
        XCTAssertEqual(BigUInt(5).uint64Value, 5)
        XCTAssertNil((max64 + 1).uint64Value)
        XCTAssertTrue((one << 70).bit(70))
        XCTAssertFalse((one << 70).bit(69))
    }

    func testHexParsing() {
        XCTAssertEqual(BigUInt(hex: "0xFF"), 255)
        XCTAssertEqual(BigUInt(hex: "ff ff"), 0xffff)
        XCTAssertEqual(BigUInt(hex: "000000000000000000000001"), 1)
        XCTAssertNil(BigUInt(hex: ""))
        XCTAssertNil(BigUInt(hex: "0x"))
        XCTAssertNil(BigUInt(hex: "12g4"))
        let v = BigUInt(hex: "123456789abcdef0fedcba9876543210aa")!
        XCTAssertEqual(BigUInt(hex: v.description), v)
    }

    func testBytesRoundTrip() {
        var rng = TestRNG(seed: 9)
        XCTAssertEqual(BigUInt().toData(), Data())
        XCTAssertEqual(BigUInt(data: Data()), 0)
        XCTAssertEqual(BigUInt(0x0102).toBytes(), [1, 2])
        XCTAssertEqual(BigUInt(0x0102).toBytes(length: 4), [0, 0, 1, 2])
        XCTAssertEqual(BigUInt(bytes: [0, 0, 1, 2]), 0x0102)
        for bits in [1, 7, 8, 63, 64, 65, 520, 1024] {
            let v = BigUInt(randomBits: bits, using: &rng)
            XCTAssertLessThanOrEqual(v.bitWidth, bits)
            XCTAssertEqual(BigUInt(data: v.toData()), v)
            XCTAssertEqual(v.toData().first.map { $0 != 0 } ?? true, true)
        }
    }

    func testCodableIsHexString() throws {
        let v = BigUInt(hex: "deadbeefcafebabe0123456789")!
        let json = try JSONEncoder().encode([v])
        XCTAssertEqual(String(data: json, encoding: .utf8), "[\"deadbeefcafebabe0123456789\"]")
        XCTAssertEqual(try JSONDecoder().decode([BigUInt].self, from: json), [v])
        XCTAssertThrowsError(try JSONDecoder().decode([BigUInt].self, from: Data("[\"xyz\"]".utf8)))
    }

    func testRandomBelowIsInRange() {
        var rng = TestRNG(seed: 3)
        let bound = BigUInt(hex: "10000000000000001")!
        var sawHigh = false
        for _ in 0..<200 {
            let r = BigUInt.random(below: bound, using: &rng)
            XCTAssertLessThan(r, bound)
            if r.bitWidth == 65 { sawHigh = true }
        }
        _ = sawHigh // the top value is astronomically rare; only the bound matters
        XCTAssertEqual(BigUInt.random(below: 1, using: &rng), 0)
    }

    /// Property fuzz on top of the Python table: algebraic identities over many random sizes.
    func testDivisionAndInverseProperties() {
        var rng = TestRNG(seed: 77)
        for _ in 0..<400 {
            let a = BigUInt(randomBits: Int(rng.next() % 1300), using: &rng)
            var b = BigUInt(randomBits: Int(rng.next() % 700) + 1, using: &rng)
            if b.isZero { b = 1 }
            let (q, r) = a.quotientAndRemainder(dividingBy: b)
            XCTAssertLessThan(r, b)
            XCTAssertEqual(q * b + r, a)
            XCTAssertEqual((a + b) - b, a)
            if let inv = a.modInverse(b), b > 1 {
                XCTAssertEqual((a * inv) % b, 1)
            } else if b > 1 {
                XCTAssertNotEqual(BigUInt.gcd(a, b), 1)
            }
        }
    }

    func testModPowMatchesNaiveForOddAndEvenModuli() {
        var rng = TestRNG(seed: 12)
        for _ in 0..<60 {
            let m = BigUInt(randomBits: 200, using: &rng) + 2
            let base = BigUInt(randomBits: 300, using: &rng)
            let e = BigUInt(randomBits: 40, using: &rng)
            var expected = BigUInt(1)
            let bits = e.bitWidth
            var i = bits - 1
            while i >= 0 {
                expected = (expected * expected) % m
                if e.bit(i) { expected = (expected * base) % m }
                i -= 1
            }
            XCTAssertEqual(base.modPow(e, m), expected % m)
        }
    }

    /// The windowed Montgomery pow (odd moduli) against plain square-and-multiply, across window boundaries:
    /// exponents of 1–9 bits, around limb edges, and the 1024-bit sizes the lock round uses.
    func testWindowedMontgomeryPowMatchesSquareAndMultiply() {
        var rng = TestRNG(seed: 13)
        for exponentBits in [1, 2, 3, 4, 5, 7, 8, 9, 63, 64, 65, 128, 255, 256, 1023, 1024] {
            for modulusBits in [64, 130, 1024] {
                var m = BigUInt(randomBits: modulusBits, using: &rng)
                if m.isEven { m = m + 1 }
                guard m > 1 else { continue }
                let base = BigUInt(randomBits: modulusBits + 7, using: &rng)
                let low = exponentBits > 1 ? BigUInt(randomBits: exponentBits - 1, using: &rng) : BigUInt()
                let e = (BigUInt(1) << (exponentBits - 1)) + low   // exactly `exponentBits` bits
                var expected = BigUInt(1)
                var i = e.bitWidth - 1
                while i >= 0 {
                    expected = (expected * expected) % m
                    if e.bit(i) { expected = (expected * base) % m }
                    i -= 1
                }
                XCTAssertEqual(base.modPow(e, m), expected, "e \(exponentBits) bits, m \(modulusBits) bits")
            }
        }
    }
}

final class SHA256Tests: XCTestCase {
    func testKnownVectors() {
        XCTAssertEqual(SHA256.hex(SHA256.hash([UInt8]())),
                       "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(SHA256.hex(SHA256.hash(Array("abc".utf8))),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(SHA256.hex(SHA256.hash(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        XCTAssertEqual(SHA256.hash(Data("abc".utf8)).count, 32)
    }

    func testMillionA() {
        let digest = SHA256.hash([UInt8](repeating: 0x61, count: 1_000_000))
        XCTAssertEqual(SHA256.hex(digest), "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
    }

    func testIncrementalMatchesOneShot() {
        let message = Array((0..<1000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        for split in [0, 1, 55, 56, 63, 64, 65, 127, 500, 999] {
            var h = SHA256()
            h.update(message[0..<split])
            h.update(message[split...])
            XCTAssertEqual(h.finalize(), SHA256.hash(message), "split \(split)")
        }
    }
}
