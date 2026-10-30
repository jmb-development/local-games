import Foundation

/// Deterministic, Codable random number generator (xoshiro256**) so game state stays reproducible
/// and fully serialisable. Seed it from the session seed; keep it inside your `State`.
public struct GameRNG: RandomNumberGenerator, Codable, Hashable, Sendable {
    private var s0: UInt64, s1: UInt64, s2: UInt64, s3: UInt64

    public init(seed: UInt64) {
        // SplitMix64 to expand the seed into 256 bits of state.
        var x = seed
        func next() -> UInt64 {
            x &+= 0x9E37_79B9_7F4A_7C15
            var z = x
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        s0 = next(); s1 = next(); s2 = next(); s3 = next()
        if s0 | s1 | s2 | s3 == 0 { s0 = 1 }
    }

    @inline(__always) private static func rotl(_ x: UInt64, _ k: UInt64) -> UInt64 {
        (x << k) | (x >> (64 - k))
    }

    public mutating func next() -> UInt64 {
        let result = GameRNG.rotl(s1 &* 5, 7) &* 9
        let t = s1 << 17
        s2 ^= s0
        s3 ^= s1
        s1 ^= s2
        s0 ^= s3
        s2 ^= t
        s3 = GameRNG.rotl(s3, 45)
        return result
    }

    /// Fisher–Yates shuffle using this generator.
    public mutating func shuffle<T>(_ array: inout [T]) {
        array.shuffle(using: &self)
    }

    public mutating func shuffled<T>(_ array: [T]) -> [T] {
        var copy = array
        copy.shuffle(using: &self)
        return copy
    }

    public mutating func int(in range: ClosedRange<Int>) -> Int {
        Int.random(in: range, using: &self)
    }

    public mutating func element<T>(of array: [T]) -> T? {
        array.randomElement(using: &self)
    }
}
