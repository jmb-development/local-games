import Foundation
import GameCore
import RealtimeKit

// MARK: - What my thumbs can do while my side fields (platform-free, so it is tested)

/// Why a phone on the fielding side has no thumb controls on a ball in play, in one short line for the play line
/// up top (`SpoonBallPlayLine`), so a child never looks at an empty screen wondering what to press. Whenever there
/// is something to do, the controls for it are up instead (`SpoonBallControlSet`): the stick (and Dive, for a ball
/// just out of reach) while the chance is mine, the throw pad while the ball is in my fielder's hand and someone is on the bases.
///
/// When live base running opens a throw (`Baseball.openLiveThrow`): at the catch, at a loose ball's pick-up, and
/// never after the throw (the one throw on from the base is the host's). So on a ball in play, my side's phone is in
/// one of these:
///
/// | The ball | My controls | The line |
/// |---|---|---|
/// | coming to my fielder (`chance.by` me, or nobody) | stick (+ Dive when only a dive gets it) | what it is doing |
/// | coming to a teammate's fielder | none | "Sam's ball" |
/// | loose (missed, through, or nobody could reach it), not yet picked up | none | "Getting the ball" |
/// | in my fielder's hand, someone on the bases | the throw pad | "Throw! Tap a base" |
/// | in my fielder's hand, nobody left on the bases | none | how my catch went |
/// | in a teammate's hand | none | "Sam's throw" |
/// | thrown, on its way | none | "Throw to 2nd", "Wait for the throw", then the call |
/// | run to the bag by the fielder with it (`HitRecord.carried`) | none | "1B takes the bag", then the call |
public enum SpoonBallFieldingWait: Sendable, Hashable {
    /// A teammate runs this chance's fielder.
    case teammatesBall(PlayerID)
    /// A teammate has the ball and picks the throw.
    case teammatesThrow(PlayerID)
    /// Nobody caught it: the fielder runs the ball down by themselves; the throw pad comes up at the pick-up.
    case gettingTheBall
    /// The ball is thrown (mine went at once, or the host's own, or the throw on from the base).
    case throwOnItsWay
    /// No throw: the fielder with the ball runs it to the bag himself (`HitRecord.carried`), fielder index, base.
    case takesTheBag(fielder: Int, base: Int)

    /// The line itself: big, short words.
    public func words(name: (PlayerID) -> String) -> String {
        switch self {
        case .teammatesBall(let id): return "\(name(id))'s ball"
        case .teammatesThrow(let id): return "\(name(id))'s throw"
        case .gettingTheBall: return "Getting the ball"
        case .throwOnItsWay: return "Wait for the throw"
        case .takesTheBag(let fielder, _): return Self.takesTheBag(fielder: fielder)
        }
    }

    /// "1B takes the bag": a fielder running the ball to the bag himself, said as that, never as a throw.
    public static func takesTheBag(fielder: Int) -> String {
        "\(SpoonBallRecorder.fielderName(fielder)) takes the bag"
    }

    /// The line's symbol.
    public var symbol: String {
        switch self {
        case .teammatesBall: return "figure.run"
        case .teammatesThrow: return "baseball.fill"
        case .gettingTheBall: return "figure.run"
        case .throwOnItsWay: return "arrow.up.forward.circle.fill"
        case .takesTheBag: return "figure.run"
        }
    }
}

extension BaseballClient {
    /// Why I have no fielding controls now (nil: I have them, or my side isn't fielding a ball in play).
    public func fieldingWait(at now: Double) -> SpoonBallFieldingWait? {
        guard isFielding, let view, view.phase == .play else { return nil }
        if let choice = view.throwChoice {
            return choice.thrower == me ? nil : .teammatesThrow(choice.thrower)
        }
        if let chance = view.chance {
            if let by = chance.by, by != me { return .teammatesBall(by) }
            return nil
        }
        guard let run = view.run, run.done == nil, let hit = view.hit else { return nil }
        if hit.throwTo == nil { return .gettingTheBall }
        if hit.carried == true, hit.relayTo == 0 || hit.relayTo == nil, let base = hit.throwTo,
           let fielder = hit.chance?.fielder {
            return .takesTheBag(fielder: fielder, base: base)
        }
        // My own throw too: once it has left the hand there is nothing to press until the call (the play line
        // says where it went for a beat first, then this; it used to fall back to how my catch went).
        return .throwOnItsWay
    }

    /// The fielder who runs the ball to `base` himself rather than throw it (`HitRecord.carried`): once the host
    /// has the throw, as it says; while my pick is still on its way, as it will have it (`Baseball.liveCaught`).
    /// Nil: a throw.
    public func carriesTo(_ base: Int, at now: Double) -> Int? {
        guard let view, view.phase == .play else { return nil }
        if let hit = view.hit, hit.throwTo == base, hit.relayTo == 0 || hit.relayTo == nil {
            return hit.carried == true ? hit.chance?.fielder : nil
        }
        guard let chance = view.chance, view.throwChoice != nil, let run = view.run else { return nil }
        let leaves = max(playTime(at: now), Baseball.liveRelease(chance))
        return Baseball.liveCaught(run, from: chance.point, leaves: leaves, to: base, fielder: chance.fielder).carried
            ? chance.fielder : nil
    }

    /// The right thumb's one button on the stick says Dive, not Catch: my run is coming up just short and a dive
    /// would cover it (`showsDive`). Pressing it then IS the try, a dive (`rightThumbPress`): there is no second
    /// press, and no separate Dive button to find.
    public func diveIsTheTry(at now: Double) -> Bool { showsDive(at: now) }

    /// The right thumb went down on the stick layer: the dive when the button says Dive, otherwise nothing (a
    /// routine ball is caught by itself, `Baseball.catchesItself`; a press there could only spend the try early).
    public func rightThumbPress(at now: Double) -> [Baseball.Action] {
        diveIsTheTry(at: now) ? divePress(at: now) : catchPress(at: now)
    }

    /// The ball coming to my fielder is caught by itself as it gets there (`Baseball.catchesItself`): the play
    /// line says so, and a press does nothing.
    public func ballCatchesItself(at now: Double) -> Bool {
        guard let chance = view?.chance, view?.throwChoice == nil else { return false }
        return Baseball.catchesItself(chance, route: drawnRoute)
    }
}

// MARK: - The play line (the field shot's call, up top while my thumbs field)

/// While the ball is in play, a phone on the fielding side has its thumbs on the fielding controls (the stick
/// floats anywhere on the left half), so the bottom-left column (who is up, the call slot, how the pitch came
/// out) steps aside: John found the pitch's cards stacked exactly where his left thumb wanted the stick. Who is up
/// and the pitch don't matter once the ball is hit; the one card that does (what to do, why I can't, then the
/// call) moves up into the top slot, between the app's circles and the scoreboard (`SpoonBallLayout.topSlot`,
/// where the batting shot's turn strip sits), above everything the follow camera keeps in its box
/// (`SpoonBallFraming.followTop`: y 56 and lower on the SE, the slot ends at 46). A toast or the home run banner
/// takes the slot first (`SpoonBallTopSlot`); the column comes back with the next pitch.
public enum SpoonBallPlayLine {
    /// Whether the play line is up (and the column stepped aside) for `me`: my side fields a ball in play.
    public static func isUp(_ view: Baseball.PublicView, me: PlayerID) -> Bool {
        // A steal against my side while the pitch is on its way: "Stealing!" (`BaseballClient.stealIsOn`).
        if !view.finished, view.phase == .pitch, view.isFielding(me), let steal = view.steal, steal.ends == nil {
            return true
        }
        guard !view.finished, view.phase == .play, view.isFielding(me) else { return false }
        return view.chance != nil || view.hit != nil || view.throwChoice != nil
    }
}
