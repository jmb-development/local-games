import Foundation
import GameCore
import RealtimeKit
import Observation

/// The phone side of Spoon Ball, platform-free so it is tested: remembers when each pitch and play view arrived
/// (every animation is timed from that, on this phone's own clock), holds my spoon ring's spot on the zone, turns a
/// press-and-hold into a `Swing` judged right here (so contact feels instant even over a FaceTime call), and runs
/// the pitcher's wind-up gauge.
@Observable
public final class BaseballClient {
    public let me: PlayerID
    public private(set) var view: Baseball.PublicView?

    /// When the current pitch view arrived (local seconds) and which pitch it is.
    public private(set) var pitchArrival: Double = 0
    public private(set) var pitchSeen: Int?
    /// When the current play/call view arrived, and a key for it (pitch number + call).
    public private(set) var playArrival: Double = 0
    private var playKey: String?
    /// When the current aim / switch-sides phase began here.
    public private(set) var phaseArrival: Double = 0
    private var phaseKey: String?

    /// My spoon ring's spot on the zone (zone units), moved by the left thumb.
    public var batHeight: Double = 0
    public var batX: Double = 0
    /// When I started loading up a swing (pressing the right half), on this phone's clock.
    public private(set) var chargeStart: Double?
    /// My swing on the current pitch (sent once), when it started here, and the contact it made.
    public private(set) var mySwing: Baseball.Swing?
    public private(set) var mySwingAt: Double?
    public private(set) var myContact: Baseball.Contact?
    /// The take sent for this pitch (once).
    private var tookPitch: Int?

    public init(me: PlayerID) {
        self.me = me
    }

    // MARK: Views

    public func receive(_ view: Baseball.PublicView, at now: Double) {
        self.view = view
        let key = "\(view.phase.rawValue)-\(view.pitchNumber)-\(view.inning)-\(view.half)-\(view.outs)-\(view.balls)-\(view.strikes)"
        if key != phaseKey {
            phaseKey = key
            phaseArrival = now
        }
        if view.phase == .pitch, let pitch = view.pitch, pitch.number != pitchSeen {
            pitchSeen = pitch.number
            pitchArrival = now
            mySwing = nil
            mySwingAt = nil
            myContact = nil
        }
        // A load only carries from the wind-up into the pitch; anything after that is dropped.
        if !isBatting || view.phase == .play || view.phase == .switchSides || view.phase == .over { chargeStart = nil }
        if view.phase != .pitch && view.phase != .play {
            // The last swing is over once the next pitch is being aimed: the spoon follows my slider again (it
            // would otherwise stay frozen at the old swing's height in its follow-through until the next pitch).
            mySwing = nil
            mySwingAt = nil
            myContact = nil
        }
        if view.phase == .play {
            let key = "\(view.pitchNumber)-\(view.call?.rawValue ?? "")"
            if key != playKey {
                playKey = key
                playArrival = now
            }
        }
    }

    /// Am I batting / pitching right now?
    public var isBatting: Bool { view?.batter == me && view?.finished == false }
    public var isPitching: Bool { view?.pitcher == me && view?.finished == false }

    /// Seconds since the current pitch view arrived.
    public func pitchTime(at now: Double) -> Double { now - pitchArrival }
    public func playTime(at now: Double) -> Double { now - playArrival }
    public func phaseTime(at now: Double) -> Double { now - phaseArrival }

    // MARK: Batting

    /// Seconds of holding for a full-power swing.
    public static let chargeSeconds = 0.6
    /// The least power (a quick tap still swings, gently).
    public static let minimumPower = 0.15

    /// Swing power after holding for `held` seconds: rises quickly, then levels off at full.
    public static func swingPower(held: Double) -> Double {
        let u = min(max(held / chargeSeconds, 0), 1)
        return Baseball.round(minimumPower + (1 - minimumPower) * (1 - (1 - u) * (1 - u)), 3)
    }

    /// The right thumb went down: start loading the swing (any time while batting, so it can be loaded during
    /// the wind-up).
    public func beginCharge(at now: Double) {
        guard isBatting, mySwing == nil, chargeStart == nil else { return }
        chargeStart = now
    }

    /// Power of the swing being loaded, or nil when not loading.
    public func chargePower(at now: Double) -> Double? {
        chargeStart.map { Self.swingPower(held: now - $0) }
    }

    /// The right thumb lifted: swing now with the loaded power. Returns the action to send (once per pitch), or nil
    /// when there is nothing to swing at (the load is dropped).
    public func releaseSwing(at now: Double) -> Baseball.Action? {
        guard let start = chargeStart else { return nil }
        chargeStart = nil
        return swing(power: Self.swingPower(held: now - start), at: now)
    }

    /// Swings now at `power`. Returns the action to send (once per pitch), or nil when there is nothing to swing at.
    public func swing(power: Double, at now: Double) -> Baseball.Action? {
        guard isBatting, let view, view.phase == .pitch, let pitch = view.pitch, pitch.number == pitchSeen,
              mySwing == nil, tookPitch != pitch.number else { return nil }
        let time = pitchTime(at: now)
        let swing = Baseball.Swing(pitch: pitch.number, time: time, height: batHeight,
                                   power: min(max(power, 0), 1), x: batX)
        mySwing = swing
        mySwingAt = now
        myContact = Baseball.contact(pitch: pitch, swing: swing)
        return .swing(swing)
    }

    /// The report on my last swing (shown at once on my phone).
    public var myReport: Baseball.SwingReport? {
        guard let swing = mySwing, let pitch = view?.pitch, pitch.number == swing.pitch else { return nil }
        return Baseball.swingReport(pitch: pitch, swing: swing)
    }

    /// Once the pitch has gone by on this screen without a swing, tell the host (it would also time out).
    public func takeIfPassed(at now: Double) -> Baseball.Action? {
        guard isBatting, let view, view.phase == .pitch, let pitch = view.pitch, pitch.number == pitchSeen,
              mySwing == nil, tookPitch != pitch.number,
              pitchTime(at: now) >= pitch.plateTime + 0.3 else { return nil }
        tookPitch = pitch.number
        chargeStart = nil
        return .take(pitch.number)
    }

    /// Changes my spoon height by a vertical drag of `dy` points (down is +) over a control `span` points tall.
    public func moveBat(from start: Double, dy: Double, span: Double) -> Double {
        let h = start - dy / max(span, 1) * 2 * Baseball.batLimit
        batHeight = min(max(h, -Baseball.batLimit), Baseball.batLimit)
        return batHeight
    }

    /// Moves my spoon ring by a drag (`dx` right, `dy` down, points) where `span` points cover the whole range.
    public func moveReticle(from start: Vec2, dx: Double, dy: Double, span: Double) {
        let scale = 2 * Baseball.batLimit / max(span, 1)
        batX = min(max(start.x + dx * scale, -Baseball.batLimit), Baseball.batLimit)
        batHeight = min(max(start.y - dy * scale, -Baseball.batLimit), Baseball.batLimit)
    }

    // MARK: Pitching

    /// The pitch type picked, the target placed on the zone (zone units) and when the wind-up hold began.
    public var pitchKind: Baseball.PitchKind = .swirl
    public var aimTarget: Vec2?
    public private(set) var windStart: Double?
    /// The aim phase the pitching controls were set up for (they reset for each new pitch).
    private var aimKey: String?

    /// Clears the target and the gauge when a new aim phase starts. Call on every view change.
    public func resetAimIfNeeded() {
        guard let view, view.phase == .aim else {
            windStart = nil
            return
        }
        let key = "\(view.pitchNumber)-\(view.pitcher?.rawValue ?? "")"
        if key != aimKey {
            aimKey = key
            aimTarget = nil
            windStart = nil
        }
    }

    /// Places the target (clamped to where a pitch may be aimed).
    public func placeTarget(_ point: Vec2, at now: Double) {
        let limit = Baseball.aimLimit
        aimTarget = Vec2(min(max(point.x, -limit), limit), min(max(point.y, -limit), limit))
    }

    /// The pitcher pressed the wind-up button (only once a target is placed).
    public func beginWindUp(at now: Double) {
        guard isPitching, view?.phase == .aim, aimTarget != nil, windStart == nil else { return }
        windStart = now
    }

    /// The gauge's needle now (nil when not winding up).
    public func needle(at now: Double) -> Double? {
        windStart.map { Baseball.gaugeNeedle(held: now - $0, kind: pitchKind) }
    }

    /// Let go of the wind-up: the pitch to send, or nil when not winding up or it isn't my pitch.
    public func throwPitch(at now: Double) -> Baseball.Action? {
        guard let start = windStart else { return nil }
        windStart = nil
        guard isPitching, view?.phase == .aim, let target = aimTarget else { return nil }
        let release = Baseball.gaugeNeedle(held: now - start, kind: pitchKind)
        return .pitch(Self.aim(kind: pitchKind, target: target, release: release))
    }

    /// Held to the top of the gauge: it boils over and throws by itself (a wild one).
    public func throwIfBoiledOver(at now: Double) -> Baseball.Action? {
        guard let start = windStart, now - start >= pitchKind.chargeSeconds + 0.12 else { return nil }
        return throwPitch(at: now)
    }

    /// The aim to send for letting go at `release` (shared with the computer pitcher).
    public static func aim(kind: Baseball.PitchKind, target: Vec2, release: Double) -> Baseball.Aim {
        let r = Baseball.round(min(max(release, 0), 1), 3)
        return Baseball.Aim(kind: kind, x: Baseball.round(target.x, 2), y: Baseball.round(target.y, 2),
                            accuracy: Baseball.round(Baseball.pitchExecution(release: r, kind: kind), 3), release: r)
    }
}
