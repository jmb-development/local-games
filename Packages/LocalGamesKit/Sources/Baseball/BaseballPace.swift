import Foundation
import GameCore
import RealtimeKit

// MARK: - The pace

/// **The pace**: Spoon Ball plays out slower than real time so a person can follow it (the first playtests found
/// everything happened too fast to see). One knob, `pace`, game seconds a real second: every rule stays exactly as
/// it is in game seconds (pitch flight, ball flight, runner and fielder speeds, throws, the windows to swing, catch
/// and throw in, the holds before the call and the next pitch, the camera's moves), and the whole game simply runs
/// at `pace` real speed:
///
/// - the host ticks at `GameInfo.timeScale` (`HostSession`: a tick every game step, `elapsed` in game seconds),
///   and its computer players think on a clock at the same rate (`PausableBotClock(rate:)`), so a computer game
///   goes as it did before, step for step (`BaseballPaceBotTests`);
/// - every phone runs its match clock (`MatchTimeline.rate`, read through `SystemClock(timeline:)`) at the rate the
///   host's view says (`PublicView.pace`, `clockRate`), so the views, the swing, the taps and the throws all agree
///   on game time with the host, and a phone whose own build has another pace still follows the host's.
///
/// So the timing windows widen in real seconds by exactly as much as the pitch and the ball slow down: the balance
/// (who is safe, what a swing hits) is the same.
extension Baseball {
    /// Game seconds a real second: 0.75, the pace at which the game's own physics look real on the table.
    ///
    /// The scene is built at figure scale: a person is about 2.4 field units tall (`SpoonBallProportions.figure`
    /// 0.4), so a unit is about 0.73 m and the bases (27 units apart) are about 20 m, a Little League diamond. At
    /// that scale the game's gravity (24 units/s², `gravity`) is 17.5 m/s², 1.8 times the real thing, and that is
    /// what read as "ridiculously fast": every fly went up and came down too quickly to follow, and everything else
    /// was tuned to keep up with it. Gravity looks right at a pace of √(9.8 / 17.5) = 0.75 (time slowed by p
    /// slows an acceleration by p²), and at that pace the rest lands where it should, as a viewer sees it:
    ///
    /// | What                             | Game s      | Seen at 0.75 | Real                                   |
    /// |----------------------------------|-------------|--------------|----------------------------------------|
    /// | Pitch, hand to plate             | 0.8–1.2     | 1.1–1.6 s    | 0.4–0.5 s (MLB); coach pitch 0.7–1 s, a lob 1.5 s |
    /// | Home to first                    | 3.4         | 4.5 s        | 4.2–4.5 s                              |
    /// | A base after that                | 2.1         | 2.8 s        | 3–3.5 s                                |
    /// | Runner's sprint                  | 12.9 u/s    | 7.0 m/s      | 7–8.5 m/s                              |
    /// | Infield pop-up (30 u/s at 60°)   | 2.3         | 3.0 s        | 3–5 s (higher: a real diamond is bigger) |
    /// | Fly to the warning track         | 3.9         | 5.2 s        | 4–5.5 s                                |
    /// | Throw from 70 units out          | 2.0         | 2.6 s        | 2–3 s                                  |
    ///
    /// The batted ball's times are at its own tempo, `ballTempo` 0.88 (the same paths, slower, so a fielder can react).
    /// The pitch stays slower than a real one, as it should for six-year-olds (the swing's windows widen with it,
    /// 33% in real time); runs, throws and hang times are a real game's. Slower than about 0.7 the throws and the
    /// wind-up start to look like slow motion and the gravity floaty; faster than about 0.85 a fly is back to 1.4 ×
    /// gravity and a single is over before it can be followed. Change it here after a playtest: nothing else moves.
    public static let pace = 0.75

    /// The rate a phone runs its match clock at for the host's `view` (`PublicView.pace`; a view without one is from
    /// a host that plays in real time).
    public static func clockRate(_ view: PublicView?) -> Double {
        GameInfo.clockRate(view?.pace)
    }
}
