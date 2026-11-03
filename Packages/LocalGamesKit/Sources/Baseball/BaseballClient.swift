import Foundation
import GameCore
import RealtimeKit
import Observation

/// The phone side of Spoon Ball, platform-free so it is tested: remembers when each pitch and play view arrived
/// (every animation is timed from that, on this phone's own clock), holds my bat height, and turns a swipe into a
/// `Swing` judged right here, so contact feels instant even over a FaceTime call.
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

    /// My spoon height (zone units), set by the left-thumb slider.
    public var batHeight: Double = 0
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

    /// A swipe on the right half that travelled `length` points upward in `duration` seconds, finishing now.
    /// Returns the action to send (once per pitch), or nil when there is nothing to swing at.
    public func swing(length: Double, duration: Double, at now: Double) -> Baseball.Action? {
        guard isBatting, let view, view.phase == .pitch, let pitch = view.pitch, pitch.number == pitchSeen,
              mySwing == nil, tookPitch != pitch.number else { return nil }
        let time = pitchTime(at: now)
        let swing = Baseball.Swing(pitch: pitch.number, time: time, height: batHeight,
                                   power: Self.swingPower(length: length, duration: duration))
        mySwing = swing
        mySwingAt = now
        myContact = Baseball.contact(pitch: pitch, swing: swing)
        return .swing(swing)
    }

    /// Once the pitch has gone by on this screen without a swing, tell the host (it would also time out).
    public func takeIfPassed(at now: Double) -> Baseball.Action? {
        guard isBatting, let view, view.phase == .pitch, let pitch = view.pitch, pitch.number == pitchSeen,
              mySwing == nil, tookPitch != pitch.number,
              pitchTime(at: now) >= pitch.plateTime + 0.3 else { return nil }
        tookPitch = pitch.number
        return .take(pitch.number)
    }

    /// Swing power from the swipe: half from its length, half from its speed (points per second).
    public static func swingPower(length: Double, duration: Double) -> Double {
        let lengthPart = min(max((length - 30) / 190, 0), 1)
        let speed = length / max(duration, 0.016)
        let speedPart = min(max((speed - 300) / 1700, 0), 1)
        return Baseball.round(0.5 * lengthPart + 0.5 * speedPart, 3)
    }

    /// Changes my bat height by a vertical drag of `dy` points (down is +) over a control `span` points tall.
    public func moveBat(from start: Double, dy: Double, span: Double) -> Double {
        let h = start - dy / max(span, 1) * 2 * Baseball.batLimit
        batHeight = min(max(h, -Baseball.batLimit), Baseball.batLimit)
        return batHeight
    }

    // MARK: Pitching

    /// The pitch type picked, the target placed on the zone (zone units) and when the aim ring started closing.
    public var pitchKind: Baseball.PitchKind = .swirl
    public var aimTarget: Vec2?
    public var ringStart: Double?
    /// The aim phase the pitching controls were set up for (they reset for each new pitch).
    private var aimKey: String?

    /// Clears the target and ring when a new aim phase starts. Call on every view change.
    public func resetAimIfNeeded() {
        guard let view, view.phase == .aim else { return }
        let key = "\(view.pitchNumber)-\(view.pitcher?.rawValue ?? "")"
        if key != aimKey {
            aimKey = key
            aimTarget = nil
            ringStart = nil
        }
    }

    /// Places the target (clamped to where a pitch may be aimed) and starts the ring.
    public func placeTarget(_ point: Vec2, at now: Double) {
        let limit = Baseball.aimLimit
        aimTarget = Vec2(min(max(point.x, -limit), limit), min(max(point.y, -limit), limit))
        if ringStart == nil { ringStart = now }
    }

    /// Stops the ring: the pitch to send, or nil when there is no target yet or it isn't my pitch.
    public func throwPitch(at now: Double) -> Baseball.Action? {
        guard isPitching, view?.phase == .aim, let target = aimTarget, let start = ringStart else { return nil }
        let accuracy = Self.ringAccuracy(elapsed: now - start, period: pitchKind.ringPeriod)
        ringStart = nil
        return .pitch(Baseball.Aim(kind: pitchKind, x: Baseball.round(target.x, 2), y: Baseball.round(target.y, 2),
                                   accuracy: accuracy))
    }

    /// The aim ring's size (1 = wide open, 0 = closed on the target) `elapsed` seconds after it started.
    public static func ringSize(elapsed: Double, period: Double) -> Double {
        let phase = (elapsed / period).truncatingRemainder(dividingBy: 1)
        return abs(1 - 2 * phase)
    }

    /// Accuracy for stopping the ring at that size: a closed ring is perfect.
    public static func ringAccuracy(elapsed: Double, period: Double) -> Double {
        Baseball.round(1 - ringSize(elapsed: elapsed, period: period), 3)
    }
}
