import Foundation

/// Arbitrary-precision unsigned integer.
///
/// Stored as little-endian 64-bit limbs with no leading (most-significant) zero limbs, so zero is `[]`.
/// Arithmetic traps on underflow (`a - b` with `b > a`) and on division by zero, exactly like `UInt`.
/// Codable as a lowercase hex string; `description` is the same hex string.
public struct BigUInt: Sendable {
    /// Little-endian 64-bit limbs, normalised (the last limb is never zero; zero has no limbs).
    public private(set) var limbs: [UInt64]

    /// Zero.
    public init() { limbs = [] }

    /// Creates a value from a single machine word.
    public init(_ value: UInt64) { limbs = value == 0 ? [] : [value] }

    /// Creates a value from little-endian limbs (leading zero limbs are dropped).
    public init(limbs: [UInt64]) {
        self.limbs = limbs
        normalize()
    }

    @inline(__always) init(normalizedLimbs: [UInt64]) { limbs = normalizedLimbs }

    @inline(__always) mutating func normalize() {
        while let last = limbs.last, last == 0 { limbs.removeLast() }
    }

    /// True for zero.
    public var isZero: Bool { limbs.isEmpty }

    /// True when the value is divisible by two (zero is even).
    public var isEven: Bool { (limbs.first ?? 0) & 1 == 0 }

    /// Number of significant bits (0 for zero, 1 for one, 64 for `UInt64.max`).
    public var bitWidth: Int {
        guard let top = limbs.last else { return 0 }
        return limbs.count * 64 - top.leadingZeroBitCount
    }

    /// The value as a `UInt64`, or nil when it does not fit.
    public var uint64Value: UInt64? {
        switch limbs.count {
        case 0: return 0
        case 1: return limbs[0]
        default: return nil
        }
    }

    /// Returns bit `index` (0 = least significant).
    public func bit(_ index: Int) -> Bool {
        let w = index >> 6
        guard index >= 0, w < limbs.count else { return false }
        return (limbs[w] >> UInt64(index & 63)) & 1 == 1
    }
}

// MARK: - Literals, equality, ordering

extension BigUInt: ExpressibleByIntegerLiteral {
    /// Creates a value from an integer literal.
    public init(integerLiteral value: UInt64) { self.init(value) }
}

extension BigUInt: Equatable, Hashable {}

extension BigUInt: Comparable {
    /// Numeric ordering.
    public static func < (a: BigUInt, b: BigUInt) -> Bool { compare(a.limbs, b.limbs) < 0 }

    static func compare(_ a: [UInt64], _ b: [UInt64]) -> Int {
        if a.count != b.count { return a.count < b.count ? -1 : 1 }
        var i = a.count - 1
        while i >= 0 {
            if a[i] != b[i] { return a[i] < b[i] ? -1 : 1 }
            i -= 1
        }
        return 0
    }
}

// MARK: - Addition, subtraction, multiplication

extension BigUInt {
    /// Sum.
    public static func + (a: BigUInt, b: BigUInt) -> BigUInt {
        let (long, short) = a.limbs.count >= b.limbs.count ? (a.limbs, b.limbs) : (b.limbs, a.limbs)
        var r = [UInt64](repeating: 0, count: long.count + 1)
        var carry: UInt64 = 0
        for i in 0..<long.count {
            let (s1, o1) = long[i].addingReportingOverflow(i < short.count ? short[i] : 0)
            let (s2, o2) = s1.addingReportingOverflow(carry)
            r[i] = s2
            carry = (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
        }
        r[long.count] = carry
        return BigUInt(limbs: r)
    }

    /// Difference. Traps when `b > a`.
    public static func - (a: BigUInt, b: BigUInt) -> BigUInt {
        precondition(compare(a.limbs, b.limbs) >= 0, "BigUInt subtraction underflow")
        var r = a.limbs
        var borrow: UInt64 = 0
        for i in 0..<r.count {
            let (s1, o1) = r[i].subtractingReportingOverflow(i < b.limbs.count ? b.limbs[i] : 0)
            let (s2, o2) = s1.subtractingReportingOverflow(borrow)
            r[i] = s2
            borrow = (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
            if borrow == 0 && i >= b.limbs.count { break }
        }
        return BigUInt(limbs: r)
    }

    /// Product (schoolbook).
    public static func * (a: BigUInt, b: BigUInt) -> BigUInt {
        if a.isZero || b.isZero { return BigUInt() }
        let n = a.limbs.count, m = b.limbs.count
        var r = [UInt64](repeating: 0, count: n + m)
        a.limbs.withUnsafeBufferPointer { ap in
            b.limbs.withUnsafeBufferPointer { bp in
                r.withUnsafeMutableBufferPointer { rp in
                    for i in 0..<n {
                        let ai = ap[i]
                        if ai == 0 { continue }
                        var carry: UInt64 = 0
                        for j in 0..<m {
                            let (hi, lo) = ai.multipliedFullWidth(by: bp[j])
                            let (s1, o1) = lo.addingReportingOverflow(rp[i + j])
                            let (s2, o2) = s1.addingReportingOverflow(carry)
                            rp[i + j] = s2
                            carry = hi &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
                        }
                        rp[i + m] = carry
                    }
                }
            }
        }
        return BigUInt(limbs: r)
    }

    /// In-place sum.
    public static func += (a: inout BigUInt, b: BigUInt) { a = a + b }
    /// In-place difference. Traps on underflow.
    public static func -= (a: inout BigUInt, b: BigUInt) { a = a - b }
    /// In-place product.
    public static func *= (a: inout BigUInt, b: BigUInt) { a = a * b }
}

// MARK: - Shifts

extension BigUInt {
    /// Left shift by `n` bits (`n >= 0`).
    public static func << (a: BigUInt, n: Int) -> BigUInt {
        precondition(n >= 0, "negative shift")
        if a.isZero || n == 0 { return a }
        let words = n / 64, bits = UInt64(n % 64)
        var r = [UInt64](repeating: 0, count: a.limbs.count + words + 1)
        for i in 0..<a.limbs.count {
            let v = a.limbs[i]
            r[i + words] |= v << bits
            if bits != 0 { r[i + words + 1] = v >> (64 - bits) }
        }
        return BigUInt(limbs: r)
    }

    /// Right shift by `n` bits (`n >= 0`).
    public static func >> (a: BigUInt, n: Int) -> BigUInt {
        precondition(n >= 0, "negative shift")
        let words = n / 64, bits = UInt64(n % 64)
        if words >= a.limbs.count { return BigUInt() }
        var r = [UInt64](repeating: 0, count: a.limbs.count - words)
        for i in 0..<r.count {
            var v = a.limbs[i + words] >> bits
            if bits != 0 && i + words + 1 < a.limbs.count { v |= a.limbs[i + words + 1] << (64 - bits) }
            r[i] = v
        }
        return BigUInt(limbs: r)
    }

    /// In-place left shift.
    public static func <<= (a: inout BigUInt, n: Int) { a = a << n }
    /// In-place right shift.
    public static func >>= (a: inout BigUInt, n: Int) { a = a >> n }
}

// MARK: - Hex, bytes, Codable

extension BigUInt: CustomStringConvertible {
    /// Lowercase hexadecimal without prefix ("0" for zero).
    public var description: String {
        guard let top = limbs.last else { return "0" }
        var s = String(top, radix: 16)
        for limb in limbs.dropLast().reversed() {
            let h = String(limb, radix: 16)
            s += String(repeating: "0", count: 16 - h.count) + h
        }
        return s
    }

    /// Lowercase hexadecimal (same as `description`).
    public var hexString: String { description }

    /// Parses hexadecimal (either case, optional `0x` prefix; spaces and underscores are ignored).
    /// Returns nil for an empty string or any other character.
    public init?(hex: String) {
        var digits = Substring(hex)
        if digits.hasPrefix("0x") || digits.hasPrefix("0X") { digits = digits.dropFirst(2) }
        var nibbles: [UInt8] = []
        nibbles.reserveCapacity(digits.utf8.count)
        for c in digits.utf8 {
            switch c {
            case 48...57: nibbles.append(c - 48)
            case 97...102: nibbles.append(c - 87)
            case 65...70: nibbles.append(c - 55)
            case 32, 95, 10, 9: continue
            default: return nil
            }
        }
        guard !nibbles.isEmpty else { return nil }
        var r = [UInt64](repeating: 0, count: (nibbles.count + 15) / 16)
        for (k, nib) in nibbles.reversed().enumerated() {
            r[k / 16] |= UInt64(nib) << UInt64((k % 16) * 4)
        }
        self.init(limbs: r)
    }

    /// Big-endian bytes, minimal length (zero is empty).
    public func toBytes() -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(limbs.count * 8)
        for limb in limbs.reversed() {
            for k in stride(from: 56, through: 0, by: -8) { out.append(UInt8(truncatingIfNeeded: limb >> UInt64(k))) }
        }
        if let first = out.firstIndex(where: { $0 != 0 }) { return Array(out[first...]) }
        return []
    }

    /// Big-endian bytes left-padded with zeros to exactly `length` bytes. Traps if the value does not fit.
    public func toBytes(length: Int) -> [UInt8] {
        let b = toBytes()
        precondition(b.count <= length, "BigUInt does not fit in \(length) bytes")
        return [UInt8](repeating: 0, count: length - b.count) + b
    }

    /// Big-endian bytes, minimal length (zero is empty `Data`).
    public func toData() -> Data { Data(toBytes()) }

    /// Big-endian bytes left-padded to `length` bytes.
    public func toData(length: Int) -> Data { Data(toBytes(length: length)) }

    /// Creates a value from big-endian bytes (empty is zero).
    public init<Bytes: Sequence>(bytes: Bytes) where Bytes.Element == UInt8 {
        let arr = Array(bytes)
        var r = [UInt64](repeating: 0, count: (arr.count + 7) / 8)
        for (k, byte) in arr.reversed().enumerated() {
            r[k / 8] |= UInt64(byte) << UInt64((k % 8) * 8)
        }
        self.init(limbs: r)
    }

    /// Creates a value from big-endian bytes (empty is zero).
    public init(data: Data) { self.init(bytes: data) }
}

extension BigUInt: Codable {
    /// Decodes from a hex string.
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let v = BigUInt(hex: s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid BigUInt hex: \(s.prefix(40))")
        }
        self = v
    }

    /// Encodes as a lowercase hex string.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

// MARK: - Randomness

extension BigUInt {
    /// A uniformly random value in `0 ..< 2^bits`.
    public init<R: RandomNumberGenerator>(randomBits bits: Int, using rng: inout R) {
        precondition(bits >= 0)
        let words = (bits + 63) / 64
        var r = [UInt64](repeating: 0, count: words)
        for i in 0..<words { r[i] = rng.next() }
        let extra = words * 64 - bits
        if extra > 0, words > 0 { r[words - 1] &= UInt64.max >> UInt64(extra) }
        self.init(limbs: r)
    }

    /// A uniformly random value in `0 ..< bound` (rejection sampling). `bound` must be non-zero.
    public static func random<R: RandomNumberGenerator>(below bound: BigUInt, using rng: inout R) -> BigUInt {
        precondition(!bound.isZero, "random(below: 0)")
        let bits = bound.bitWidth
        while true {
            let candidate = BigUInt(randomBits: bits, using: &rng)
            if candidate < bound { return candidate }
        }
    }
}
