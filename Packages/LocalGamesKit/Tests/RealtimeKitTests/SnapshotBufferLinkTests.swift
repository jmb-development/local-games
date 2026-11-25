import XCTest
import Networking
@testable import RealtimeKit

/// The snapshot buffer over made-up links (`LinkModel`): a host ticking at 30 Hz, its snapshots carried by a link
/// with the profile's latency, jitter, loss and stalls, drawn at 120 Hz. Measures what a player sees of the others:
/// frames where they stand still, the biggest hop in one frame, and how far behind the host they are drawn.
final class SnapshotBufferLinkTests: XCTestCase {
    static let dt = 1.0 / 30
    static let refresh = 120.0

    /// The same Wi-Fi network: a few milliseconds each way, up to 15 ms of jitter, the odd update lost. Assumed.
    static let sameWiFi = LaggedTransport.Settings(latency: 0.004, jitter: 0.015, unreliableDrop: 0.01)

    struct Measure {
        var frames = 0
        /// Frames on which the others did not move at all (the buffer had run dry).
        var frozen = 0
        /// The most host time the view moved through in one frame (seconds; a steady frame moves 1/120 s).
        var worstJump = 0.0
        /// Frames on which the view moved backwards.
        var rewinds = 0
        /// Sum of how far behind the host's clock the drawn moment was (seconds).
        var behind = 0.0

        var frozenShare: Double { frames > 0 ? Double(frozen) / Double(frames) : 0 }
        var meanBehind: Double { frames > 0 ? behind / Double(frames) : 0 }

        mutating func add(_ other: Measure) {
            frames += other.frames
            frozen += other.frozen
            worstJump = max(worstJump, other.worstJump)
            rewinds += other.rewinds
            behind += other.behind
        }
    }

    /// One run of `seconds` (the first two left out while the buffer settles).
    static func run(_ link: LaggedTransport.Settings, delay: Double, adaptive: Bool, seed: UInt64,
                    seconds: Double = 20) -> Measure {
        var model = LinkModel(settings: link, seed: seed)
        var hostTimer = SplitMix(seed: seed &+ 99)
        var arrivals: [(at: Double, tick: Int)] = []
        var tick = 0
        while Double(tick) * dt < seconds + 1 {
            // The host's timer fires up to 2 ms late.
            let sent = Double(tick) * dt + Double(hostTimer.next() % 2000) / 1_000_000
            if let at = model.deliveryTime(sentAt: sent, reliable: false) { arrivals.append((at, tick)) }
            tick += 1
        }
        arrivals.sort { $0.at < $1.at }
        var buffer = SnapshotBuffer<Double>(delay: delay, tickInterval: dt, adaptive: adaptive ? .standard : nil)
        var m = Measure()
        var next = 0
        var last: Double?
        var frame = 0
        while true {
            frame += 1
            let t = Double(frame) / refresh
            guard t < seconds else { break }
            while next < arrivals.count, arrivals[next].at <= t {
                buffer.insert(Double(arrivals[next].tick), tick: arrivals[next].tick, receivedAt: arrivals[next].at)
                next += 1
            }
            guard let shown = buffer.samplePair(renderTime: t)?.tick else { continue }
            defer { last = shown }
            guard t > 2, let last else { continue }
            let moved = (shown - last) * dt
            m.frames += 1
            if moved <= 1e-9 { m.frozen += 1 }
            if moved < -1e-9 { m.rewinds += 1 }
            m.worstJump = max(m.worstJump, moved)
            m.behind += t - shown * dt
        }
        return m
    }

    static func runs(_ link: LaggedTransport.Settings, delay: Double = 0.1, adaptive: Bool,
                     seeds: ClosedRange<UInt64> = 1...6) -> Measure {
        var total = Measure()
        for seed in seeds { total.add(run(link, delay: delay, adaptive: adaptive, seed: seed)) }
        return total
    }

    // MARK: The buffer over each link

    /// Peer-to-peer Wi-Fi: with a fixed delay the others freeze in every stall longer than the delay, then hop
    /// forward when the burst lands. The adaptive delay grows to cover the stalls, so they keep moving.
    func testAdaptiveDelayRidesOutPeerToPeerStalls() {
        let fixed = Self.runs(.peerToPeer, adaptive: false)
        let adaptive = Self.runs(.peerToPeer, adaptive: true)
        XCTAssertEqual(adaptive.rewinds, 0, "never moves backwards")
        XCTAssertLessThan(adaptive.frozenShare, fixed.frozenShare / 3, "far fewer frozen frames")
        XCTAssertLessThan(adaptive.worstJump, fixed.worstJump / 2, "no hop when a burst lands")
        // A frame never moves more than a few frames' worth: no visible hop.
        XCTAssertLessThan(adaptive.worstJump, 4 / Self.refresh)
        // The price: drawn further behind, but within the buffer's ceiling.
        XCTAssertLessThan(adaptive.meanBehind, SnapshotBuffer<Double>.Adaptive.standard.maxDelay + Self.dt)
    }

    /// The same Wi-Fi network: the adaptive delay stays at the fixed one (the good case is not made worse).
    func testAdaptiveDelayStaysPutOnASteadyLink() {
        let fixed = Self.runs(Self.sameWiFi, adaptive: false)
        let adaptive = Self.runs(Self.sameWiFi, adaptive: true)
        XCTAssertEqual(adaptive.rewinds, 0)
        XCTAssertLessThanOrEqual(adaptive.frozen, fixed.frozen)
        XCTAssertEqual(adaptive.meanBehind, fixed.meanBehind, accuracy: 0.01, "no extra delay")
        XCTAssertLessThan(adaptive.worstJump, 2 / Self.refresh)
    }

    /// A FaceTime call (120 ms plus up to 60 ms of jitter each way): smoother than or as smooth as a fixed delay.
    func testAdaptiveDelayOverACall() {
        let link = SimulatedLag.faceTime.settings!
        let fixed = Self.runs(link, adaptive: false)
        let adaptive = Self.runs(link, adaptive: true)
        XCTAssertEqual(adaptive.rewinds, 0)
        XCTAssertLessThanOrEqual(adaptive.frozenShare, fixed.frozenShare)
        XCTAssertLessThanOrEqual(adaptive.worstJump, fixed.worstJump + 1e-9)
        XCTAssertLessThan(adaptive.worstJump, 4 / Self.refresh)
    }

    /// Prints the numbers (set `SMOOTH_REPORT` to see them).
    func testReportLinks() {
        guard ProcessInfo.processInfo.environment["SMOOTH_REPORT"] != nil else { return }
        let links: [(String, LaggedTransport.Settings)] = [
            ("same Wi-Fi", Self.sameWiFi), ("FaceTime", SimulatedLag.faceTime.settings!),
            ("bad call", SimulatedLag.rough.settings!), ("no Wi-Fi", .peerToPeer),
        ]
        for (name, link) in links {
            for delay in [0.1, 0.15] {
                for adaptive in [false, true] {
                    let m = Self.runs(link, delay: delay, adaptive: adaptive)
                    print(String(format: "LINK %@ delay %.2f %@: frozen %.1f%%, worst hop %.0f ms, behind host %.0f ms, rewinds %d",
                                 name, delay, adaptive ? "adaptive" : "fixed   ", m.frozenShare * 100,
                                 m.worstJump * 1000, m.meanBehind * 1000, m.rewinds))
                }
            }
        }
    }
}

/// A seedable generator for the host's timer jitter.
private struct SplitMix {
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
