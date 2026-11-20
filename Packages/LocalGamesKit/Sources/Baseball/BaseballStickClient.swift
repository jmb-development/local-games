import Foundation
import GameCore
import RealtimeKit

// MARK: - Fielding on the stick, on the phone

/// The phone's side of fielding on the stick (`BaseballStick.swift`): the left thumb's stick turned into steering
/// marks for the host (sent at most `Baseball.chaseSendRate` a second and only for a real change, drawn here at
/// once), and the right thumb's Catch and Dive turned into tries, judged here at once as the host will judge them.
extension BaseballClient {
    /// Whether this phone fields on the stick: every build that lets its player run the fielder
    /// (`steeringEnabled`, the `Baseball.chaseFielding` gate). Off, the catch is the old tap anywhere.
    public var usesStick: Bool { steeringEnabled }

    /// The left thumb moved the stick to `stick` (`SpoonBallStick.vector`). Steers the fielder the way it points
    /// through the camera as it is now, until the ball arrives.
    public func stickMoved(_ stick: Vec2, now: Double) -> Baseball.Action? {
        let length = stick.length
        stickScreen = length > 1 ? stick * (1 / length) : stick
        guard usesStick, steersChance else { return nil }
        return sendStick(now: now, force: false)
    }

    /// The left thumb came off the stick: let go (on Easy the fielder jogs on to the ball, on Pro they pull up).
    public func stickReleased(now: Double) -> Baseball.Action? {
        guard stickScreen != nil else { return nil }
        stickScreen = nil
        guard usesStick, steersChance else { return nil }
        return sendStick(now: now, force: true)
    }

    /// The stick as the field has it now: through this frame's camera (`Baseball.stickToField`).
    public func stickField(_ stick: Vec2) -> Vec2 { Baseball.stickToField(stick, shot: cameraShot) }

    /// Sends the stick as it is now (let go: length 0), if it says something new: never before it is first pushed
    /// (until then the fielder runs by itself, as ever), and while held only once it has changed by
    /// `Baseball.stickSendChange` (or gone to or from let go). One that comes too soon after the last mark waits
    /// for the slot (`queuedMark`, drawn at once, the latest replacing any waiting one; `chaseTick` sends it).
    func sendStick(now: Double, force: Bool) -> Baseball.Action? {
        guard let view, let chance = view.chance, steersChance else { return nil }
        let time = playTime(at: now)
        guard time < chance.time else { return nil }
        let field = stickScreen.map { stickField($0) } ?? .zero
        let last = queuedMark?.stick ?? lastSentStick
        if last == nil, field.length < 1e-9 { return nil }
        if let last {
            let still = field.length < 1e-9, wasStill = last.length < 1e-9
            if still && wasStill { return nil }
            if !force, still == wasStill, (field - last).length < Baseball.stickSendChange { return nil }
        }
        guard slotIsFree(at: now) else {
            queuedMark = (target: nil, stick: field, time: time)
            refreshDrawnRoute()
            return nil
        }
        return emitMark(target: nil, stick: field, time: time, now: now)
    }

    // MARK: Catch and Dive

    /// The Catch button. Too early (before the catch band) the first press is forgiven ("Wait for it"); after that
    /// a press is the try. On Easy a press a beat before the window waits for it (`tryOrWait`); on Pro it is taken
    /// as it comes. Not running the chance: the old tap (`field`).
    public func catchPress(at now: Double) -> Baseball.Action? {
        guard usesStick, steersChance, let chance = view?.chance else { return field(at: now) }
        let time = playTime(at: now)
        if time < Baseball.chaseBandOpens(chance) {
            if earlyTapAt == nil {
                earlyTapAt = now
                return nil
            }
            return tryCatch(at: now)
        }
        return Baseball.stickHelps(chance) ? tryOrWait(at: now) : tryCatch(at: now)
    }

    /// The Dive button: a dive now, the way the stick points (or at the ball with the stick let go). Too early,
    /// the first press is forgiven as Catch's is.
    public func divePress(at now: Double) -> Baseball.Action? {
        guard usesStick, steersChance, let chance = view?.chance else { return nil }
        let time = playTime(at: now)
        if time < Baseball.chaseBandOpens(chance), earlyTapAt == nil {
            earlyTapAt = now
            return nil
        }
        var toward = diveTowardBall(route: drawnRoute, chance: chance, at: time)
        if let stick = stickScreen, stick.length > 0.25 {
            let field = stickField(stick)
            if field.length > 1e-6 { toward = field * (1 / field.length) }
        }
        return tryCatch(at: now, dive: toward)
    }

    /// The way at the ball from where my fielder is at play-clock `time` (unit length).
    func diveTowardBall(route: [Baseball.ChaseMark], chance: Baseball.FieldChance, at time: Double) -> Vec2 {
        let at = Baseball.steeredPosition(route: route, fielder: chance.fielder, chance: chance,
                                          at: min(time, chance.time))
        var d = Baseball.nearerSpot(chance, to: at) - at
        if d.length < 1e-6 { d = chance.point - Baseball.fielderHomes[chance.fielder] }
        if d.length < 1e-6 { d = Vec2(0, 1) }
        return d * (1 / d.length)
    }

    /// "Dive!" on the stick: the catch band is open and, the way the run is going, my fielder will be just out of
    /// reach as the ball arrives, within a dive of it.
    func stickShowsDive(at now: Double) -> Bool {
        guard steersChance, chaseBandIsOpen(at: now), let chance = view?.chance else { return false }
        let gap = Baseball.chaseGap(route: drawnRoute, chance: chance)
        return gap > Baseball.fielderReach + 1e-6 && gap <= Baseball.fielderReach + Baseball.diveRange
    }

    /// The Catch button's timing cue now (`Baseball.catchCue`), while a chance is mine to run.
    public func catchCue(at now: Double) -> Baseball.CatchCue? {
        guard steersChance, let chance = view?.chance else { return nil }
        return Baseball.catchCue(at: playTime(at: now), chance: chance, route: drawnRoute)
    }

    /// How my last try went (`Baseball.catchFeel`), for the call slot and the haptics; nil before a try.
    public var myCatchFeel: Baseball.CatchFeel? {
        guard let made = myCatchMade, let attempt = myCatch, let window = myCatchWindow,
              let chance = view?.chance ?? view?.hit?.chance ?? view?.foul else { return nil }
        return Baseball.catchFeel(made: made, reached: myCatchReached ?? false, time: attempt.time, chance: chance,
                                  window: window)
    }

    /// My last try's misplay (`Baseball.misplay`): the glove got to the ball but didn't hold it.
    public var myMisplay: Baseball.Misplay? {
        guard myCatchMade == false, let attempt = myCatch,
              let chance = view?.chance ?? view?.hit?.chance ?? view?.foul else { return nil }
        var plain = chance
        plain.layout = nil
        plain.layoutX = nil
        plain.layoutY = nil
        return Baseball.misplay(attempt, chance: plain, route: drawnRoute)
    }
}
