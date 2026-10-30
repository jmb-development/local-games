import Foundation

// MARK: - Division (Knuth, TAOCP vol. 2, 4.3.1, Algorithm D, base 2^64)

extension BigUInt {
    /// Quotient and remainder. Traps when `divisor` is zero.
    public func quotientAndRemainder(dividingBy divisor: BigUInt) -> (quotient: BigUInt, remainder: BigUInt) {
        precondition(!divisor.isZero, "BigUInt division by zero")
        if BigUInt.compare(limbs, divisor.limbs) < 0 { return (BigUInt(), self) }
        if divisor.limbs.count == 1 {
            let (q, r) = divideBySingleLimb(divisor.limbs[0])
            return (q, BigUInt(r))
        }
        return BigUInt.knuthDivide(limbs, divisor.limbs)
    }

    /// Division by a one-limb divisor.
    func divideBySingleLimb(_ d: UInt64) -> (BigUInt, UInt64) {
        var q = [UInt64](repeating: 0, count: limbs.count)
        var rem: UInt64 = 0
        var i = limbs.count - 1
        while i >= 0 {
            let (qi, ri) = d.dividingFullWidth((rem, limbs[i]))
            q[i] = qi
            rem = ri
            i -= 1
        }
        return (BigUInt(limbs: q), rem)
    }

    /// Algorithm D for divisors of two or more limbs, `u >= v`.
    static func knuthDivide(_ u: [UInt64], _ v: [UInt64]) -> (quotient: BigUInt, remainder: BigUInt) {
        let n = v.count
        let m = u.count - n
        let shift = UInt64(v[n - 1].leadingZeroBitCount)
        // D1: normalise so the divisor's top bit is set.
        var vn = [UInt64](repeating: 0, count: n)
        var un = [UInt64](repeating: 0, count: u.count + 1)
        for i in stride(from: n - 1, to: 0, by: -1) {
            vn[i] = (v[i] << shift) | (shift == 0 ? 0 : v[i - 1] >> (64 - shift))
        }
        vn[0] = v[0] << shift
        un[u.count] = shift == 0 ? 0 : u[u.count - 1] >> (64 - shift)
        for i in stride(from: u.count - 1, to: 0, by: -1) {
            un[i] = (u[i] << shift) | (shift == 0 ? 0 : u[i - 1] >> (64 - shift))
        }
        un[0] = u[0] << shift

        var q = [UInt64](repeating: 0, count: m + 1)
        let vTop = vn[n - 1], vNext = vn[n - 2]
        vn.withUnsafeBufferPointer { vp in
            un.withUnsafeMutableBufferPointer { up in
                var j = m
                while j >= 0 {
                    // D3: estimate qhat from the top two limbs, refine with the third.
                    var qhat: UInt64
                    var rhat: UInt64
                    var rhatOverflow = false
                    if up[j + n] >= vTop {
                        qhat = UInt64.max
                        let (r, o) = up[j + n - 1].addingReportingOverflow(vTop)
                        rhat = r
                        rhatOverflow = o
                    } else {
                        (qhat, rhat) = vTop.dividingFullWidth((up[j + n], up[j + n - 1]))
                    }
                    while !rhatOverflow {
                        let (ph, pl) = qhat.multipliedFullWidth(by: vNext)
                        if ph > rhat || (ph == rhat && pl > up[j + n - 2]) {
                            qhat -= 1
                            let (r, o) = rhat.addingReportingOverflow(vTop)
                            rhat = r
                            rhatOverflow = o
                        } else {
                            break
                        }
                    }
                    // D4: multiply and subtract.
                    var carry: UInt64 = 0
                    var borrow: UInt64 = 0
                    for i in 0..<n {
                        let (ph, pl) = qhat.multipliedFullWidth(by: vp[i])
                        let (pl2, c1) = pl.addingReportingOverflow(carry)
                        carry = ph &+ (c1 ? 1 : 0)
                        let (s1, b1) = up[i + j].subtractingReportingOverflow(pl2)
                        let (s2, b2) = s1.subtractingReportingOverflow(borrow)
                        up[i + j] = s2
                        borrow = (b1 ? 1 : 0) &+ (b2 ? 1 : 0)
                    }
                    let (t1, b1) = up[j + n].subtractingReportingOverflow(carry)
                    let (t2, b2) = t1.subtractingReportingOverflow(borrow)
                    up[j + n] = t2
                    // D6: add back (rare).
                    if b1 || b2 {
                        qhat -= 1
                        var c: UInt64 = 0
                        for i in 0..<n {
                            let (a1, o1) = up[i + j].addingReportingOverflow(vp[i])
                            let (a2, o2) = a1.addingReportingOverflow(c)
                            up[i + j] = a2
                            c = (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
                        }
                        up[j + n] = up[j + n] &+ c
                    }
                    q[j] = qhat
                    j -= 1
                }
            }
        }
        // D8: unnormalise the remainder.
        var r = [UInt64](repeating: 0, count: n)
        for i in 0..<n {
            r[i] = (un[i] >> shift) | (shift == 0 ? 0 : un[i + 1] << (64 - shift))
        }
        return (BigUInt(limbs: q), BigUInt(limbs: r))
    }

    /// Quotient. Traps on division by zero.
    public static func / (a: BigUInt, b: BigUInt) -> BigUInt { a.quotientAndRemainder(dividingBy: b).quotient }
    /// Remainder. Traps on division by zero.
    public static func % (a: BigUInt, b: BigUInt) -> BigUInt { a.quotientAndRemainder(dividingBy: b).remainder }
    /// In-place quotient.
    public static func /= (a: inout BigUInt, b: BigUInt) { a = a / b }
    /// In-place remainder.
    public static func %= (a: inout BigUInt, b: BigUInt) { a = a % b }
}

// MARK: - Number theory

extension BigUInt {
    /// Greatest common divisor (gcd(0, 0) == 0).
    public static func gcd(_ a: BigUInt, _ b: BigUInt) -> BigUInt {
        var x = a, y = b
        while !y.isZero { (x, y) = (y, x % y) }
        return x
    }

    /// Greatest common divisor of `self` and `other`.
    public func gcd(_ other: BigUInt) -> BigUInt { BigUInt.gcd(self, other) }

    /// `self^exponent mod modulus` by right-to-left square-and-multiply. Odd moduli (every prime group) use
    /// Montgomery multiplication, so no division happens inside the loop; even moduli fall back to `%`.
    /// Traps when `modulus` is zero. `x^0 mod m` is `1 mod m`.
    public func modPow(_ exponent: BigUInt, _ modulus: BigUInt) -> BigUInt {
        precondition(!modulus.isZero, "modPow with zero modulus")
        if modulus.limbs == [1] { return BigUInt() }
        if exponent.isZero { return BigUInt(1) }
        if !modulus.isEven { return MontgomeryContext(modulus: modulus).pow(self, exponent) }
        var result = BigUInt(1)
        var base = self % modulus
        let bits = exponent.bitWidth
        for i in 0..<bits {
            if exponent.bit(i) { result = (result * base) % modulus }
            if i + 1 < bits { base = (base * base) % modulus }
        }
        return result
    }

    /// Multiplicative inverse modulo `modulus` (extended Euclid), or nil when `gcd(self, modulus) != 1`.
    /// The inverse modulo 1 is 0. Traps when `modulus` is zero.
    public func modInverse(_ modulus: BigUInt) -> BigUInt? {
        precondition(!modulus.isZero, "modInverse with zero modulus")
        if modulus.limbs == [1] { return BigUInt() }
        // Invariant: r_k ≡ s_k * self (mod modulus); s_k is signed (magnitude, negative).
        var r0 = modulus, r1 = self % modulus
        var s0 = (mag: BigUInt(), neg: false), s1 = (mag: BigUInt(1), neg: false)
        while !r1.isZero {
            let (q, r) = r0.quotientAndRemainder(dividingBy: r1)
            (r0, r1) = (r1, r)
            let qs = q * s1.mag
            // s2 = s0 - q * s1
            let s2: (mag: BigUInt, neg: Bool)
            if s0.neg != s1.neg {
                s2 = (s0.mag + qs, s0.neg)
            } else if s0.mag >= qs {
                s2 = (s0.mag - qs, s0.neg)
            } else {
                s2 = (qs - s0.mag, !s0.neg)
            }
            (s0, s1) = (s1, s2)
        }
        guard r0.limbs == [1] else { return nil }
        let reduced = s0.mag % modulus
        if s0.neg && !reduced.isZero { return modulus - reduced }
        return reduced
    }
}

// MARK: - Montgomery multiplication (CIOS) for odd moduli

/// Precomputed Montgomery parameters for one odd modulus.
struct MontgomeryContext {
    let modulus: [UInt64]
    let n: Int
    /// -modulus^-1 mod 2^64.
    let mPrime: UInt64
    /// R^2 mod modulus, R = 2^(64n).
    let r2: [UInt64]
    /// R mod modulus (Montgomery form of 1).
    let one: [UInt64]

    init(modulus m: BigUInt) {
        precondition(!m.isEven)
        modulus = m.limbs
        n = m.limbs.count
        var inv: UInt64 = 1
        for _ in 0..<6 { inv = inv &* (2 &- m.limbs[0] &* inv) } // Newton: doubles correct bits each step
        mPrime = 0 &- inv
        r2 = MontgomeryContext.padded(((BigUInt(1) << (128 * n)) % m).limbs, n)
        one = MontgomeryContext.padded(((BigUInt(1) << (64 * n)) % m).limbs, n)
    }

    static func padded(_ limbs: [UInt64], _ n: Int) -> [UInt64] {
        limbs + [UInt64](repeating: 0, count: n - limbs.count)
    }

    /// out = a * b * R^-1 mod m. `t` is scratch of n + 2 limbs. `out` may alias `a` or `b`.
    @inline(__always)
    func mul(_ a: UnsafePointer<UInt64>, _ b: UnsafePointer<UInt64>, _ out: UnsafeMutablePointer<UInt64>,
             _ t: UnsafeMutablePointer<UInt64>, _ mp: UnsafePointer<UInt64>) {
        let n = self.n
        t.initialize(repeating: 0, count: n + 2)
        for i in 0..<n {
            let bi = b[i]
            var c: UInt64 = 0
            for j in 0..<n {
                let (hi, lo) = a[j].multipliedFullWidth(by: bi)
                let (s1, o1) = lo.addingReportingOverflow(t[j])
                let (s2, o2) = s1.addingReportingOverflow(c)
                t[j] = s2
                c = hi &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
            }
            let (s, o) = t[n].addingReportingOverflow(c)
            t[n] = s
            t[n + 1] = o ? 1 : 0
            let u = t[0] &* mPrime
            let (hi0, lo0) = u.multipliedFullWidth(by: mp[0])
            let (_, oz) = lo0.addingReportingOverflow(t[0])
            c = hi0 &+ (oz ? 1 : 0)
            var j = 1
            while j < n {
                let (hi, lo) = u.multipliedFullWidth(by: mp[j])
                let (s1, o1) = lo.addingReportingOverflow(t[j])
                let (s2, o2) = s1.addingReportingOverflow(c)
                t[j - 1] = s2
                c = hi &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
                j += 1
            }
            let (s3, o3) = t[n].addingReportingOverflow(c)
            t[n - 1] = s3
            t[n] = t[n + 1] &+ (o3 ? 1 : 0)
        }
        // Conditional final subtraction: result < 2m, bring it below m.
        var geq = t[n] != 0
        if !geq {
            geq = true
            var i = n - 1
            while i >= 0 {
                if t[i] != mp[i] { geq = t[i] > mp[i]; break }
                i -= 1
            }
        }
        if geq {
            var borrow: UInt64 = 0
            for i in 0..<n {
                let (s1, o1) = t[i].subtractingReportingOverflow(mp[i])
                let (s2, o2) = s1.subtractingReportingOverflow(borrow)
                out[i] = s2
                borrow = (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
            }
        } else {
            for i in 0..<n { out[i] = t[i] }
        }
    }

    /// Window width for `pow`: 16 precomputed powers turn ~bits/2 multiplications into ~bits/4.
    static let window = 4

    /// base^exponent mod m in Montgomery form, left to right with a fixed 4-bit window (for a 1024-bit exponent:
    /// 1024 squarings and at most 256 + 14 multiplications instead of ~512). `exponent` must be non-zero.
    func pow(_ base: BigUInt, _ exponent: BigUInt) -> BigUInt {
        let n = self.n
        let window = MontgomeryContext.window, tableSize = 1 << window
        let reduced = MontgomeryContext.padded((base % BigUInt(normalizedLimbs: modulus)).limbs, n)
        let buffer = UnsafeMutablePointer<UInt64>.allocate(capacity: (tableSize + 3) * n + 2)
        defer { buffer.deallocate() }
        // table[k] = base^k in Montgomery form, k in 0..<16.
        let table = buffer, acc = buffer + tableSize * n, tmp = acc + n, t = tmp + n
        let bits = exponent.bitWidth
        modulus.withUnsafeBufferPointer { mpBuf in
            let mp = mpBuf.baseAddress!
            for i in 0..<n { table[i] = one[i] }
            reduced.withUnsafeBufferPointer { rb in
                r2.withUnsafeBufferPointer { r2b in mul(rb.baseAddress!, r2b.baseAddress!, table + n, t, mp) }
            }
            for k in 2..<tableSize { mul(table + (k - 1) * n, table + n, table + k * n, t, mp) }
            exponent.limbs.withUnsafeBufferPointer { eb in
                /// The exponent bits [low, low + window) as a number (bits past the top read as 0).
                func digit(_ low: Int) -> Int {
                    var d = 0
                    for j in stride(from: min(low + window, bits) - 1, through: low, by: -1) {
                        d = d << 1 | Int((eb[j >> 6] >> UInt64(j & 63)) & 1)
                    }
                    return d
                }
                var low = ((bits - 1) / window) * window   // the top (possibly partial) window
                let top = table + digit(low) * n
                for i in 0..<n { acc[i] = top[i] }
                low -= window
                while low >= 0 {
                    for _ in 0..<window { mul(acc, acc, acc, t, mp) }
                    let d = digit(low)
                    if d != 0 { mul(acc, table + d * n, acc, t, mp) }
                    low -= window
                }
            }
            // Leave Montgomery form: multiply by plain 1.
            for i in 0..<n { tmp[i] = 0 }
            tmp[0] = 1
            mul(acc, tmp, acc, t, mp)
        }
        return BigUInt(limbs: Array(UnsafeBufferPointer(start: acc, count: n)))
    }
}
