import Foundation

/// When each message sent over a made-up link arrives, or that it is lost: the arithmetic behind `LaggedTransport`,
/// kept free of clocks and tasks so tests can run it on simulated time (`deliveryTime(sentAt:reliable:)` with
/// seconds since the link opened, sends in time order).
///
/// Besides a fixed latency and random jitter per message, a link can have **stalls**: windows when nothing gets
/// through, after which everything held arrives in one burst. That is how peer-to-peer Wi-Fi (AWDL) behaves: the
/// radio is time-shared, so now and then it leaves the channel the phones talk on (to scan, or to serve a Wi-Fi
/// network) and traffic waits for it to come back. Losses can come in **runs** too (`dropRun`).
public struct LinkModel: Sendable {
    public let settings: LaggedTransport.Settings
    private var rng: SplitMix64
    /// The current or next stall, in link seconds (`nil`: no stalls).
    private var stall: (start: Double, end: Double)?
    private var lastDropped = false

    /// A link with `settings`; the same `seed` gives the same arrivals.
    public init(settings: LaggedTransport.Settings, seed: UInt64) {
        self.settings = settings
        rng = SplitMix64(seed: seed)
        if let every = settings.stallEvery, settings.stallLength != nil {
            let start = Self.pick(every, &rng)
            stall = (start, start + Self.pick(settings.stallLength!, &rng))
        }
    }

    /// When a message sent at `sentAt` (link seconds, never earlier than the previous call's) arrives, or `nil` when
    /// it is lost (unreliable messages only). A message sent during a stall is held until the stall ends and then
    /// arrives with the rest of the burst, in the order sent.
    public mutating func deliveryTime(sentAt t: Double, reliable: Bool) -> Double? {
        if !reliable, settings.unreliableDrop > 0 {
            let chance = lastDropped ? max(settings.dropRun, settings.unreliableDrop) : settings.unreliableDrop
            lastDropped = Double.random(in: 0..<1, using: &rng) < chance
            if lastDropped { return nil }
        }
        if let every = settings.stallEvery, let length = settings.stallLength {
            while let s = stall, t >= s.end {
                let start = s.end + Self.pick(every, &rng)
                stall = (start, start + Self.pick(length, &rng))
            }
            if let s = stall, t >= s.start {
                // Held until the radio is back: out in send order, a fraction of a millisecond apart.
                return s.end + settings.latency + (t - s.start) * 0.01
            }
        }
        let jitter = settings.jitter > 0 ? Double.random(in: 0..<settings.jitter, using: &rng) : 0
        return t + settings.latency + jitter
    }

    private static func pick(_ range: ClosedRange<Double>, _ rng: inout SplitMix64) -> Double {
        range.lowerBound < range.upperBound ? Double.random(in: range, using: &rng) : range.lowerBound
    }
}

/// A small seedable random number generator (SplitMix64), so a made-up link can be replayed exactly in tests.
struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
