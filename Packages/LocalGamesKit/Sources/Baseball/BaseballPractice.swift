import Foundation
import GameCore
import AppUI
import RealtimeKit

/// **Practice** (test builds only, `SpoonBallPractice.available`): set up one situation in a solo match against the
/// computer and play it again and again, on the normal host, so every rule and drawing in the real path runs.
///
/// A situation is the outs, the runners on base and the count, the part the person plays (batting and running, or
/// pitching and fielding) and the ball: a live pitch, or a scripted ball put in play.
///
/// How it reaches the host: the phone that hosts the solo match calls `SpoonBallPractice.request(_:for:)`. The host's
/// next tick (`Baseball.reduce`, before the game's own step) takes it (`takeRequest`) and sets the match up
/// (`Baseball.applyPractice`): the bases, outs and count, who bats and pitches, and a fresh aim phase. Nothing new
/// goes on the wire; the phones just see the next view.
///
/// **The scripted-ball hook** (`State.practiceBall`, test builds only): a scripted ball is stored on the host's
/// state as a `BallLaunch` (exit speed, launch angle and spray). The next pitch is then put in play exactly that way,
/// whatever the batter does: a swing, hit or miss, is contact (`Baseball.resolveSwing` reads it in place of the
/// swing's own contact and spread), and a pitch let go (or a computer that takes) is swung at for them
/// (`Baseball.resolveTake`). It is used once and cleared. In App Store builds nothing ever sets it, so the two
/// lines that read it never fire.
public struct SpoonBallPractice: Codable, Hashable, Sendable {
    /// Whether this build offers practice (Xcode and Labs builds; never the App Store's).
    public static let available = AppModel.isTestBuild

    /// The part the person plays.
    public enum Role: String, Codable, CaseIterable, Sendable {
        /// Bat and run the runners; the computer pitches and fields.
        case bat
        /// Pitch and field; the computer bats. With a scripted ball the pitch is thrown for you.
        case field

        public var title: String { self == .bat ? "Bat and run" : "Field" }
    }

    /// The ball. `live`: a real pitch and a real swing. Every other case is a scripted ball (`launch`).
    public enum Ball: String, Codable, CaseIterable, Sendable {
        case live, random
        case grounderShort, grounderSecond, grounderThird, grounderFirst, comebacker
        case lineLeft, lineCentre, lineRight
        case gapLeft, gapRight
        case deepFly, popUp, bunt, homeRun

        public var title: String {
            switch self {
            case .live: return "Live pitch"
            case .random: return "Any ball"
            case .grounderShort: return "Grounder to short"
            case .grounderSecond: return "Grounder to second"
            case .grounderThird: return "Grounder to third"
            case .grounderFirst: return "Grounder to first"
            case .comebacker: return "Comebacker"
            case .lineLeft: return "Liner to left"
            case .lineCentre: return "Liner to centre"
            case .lineRight: return "Liner to right"
            case .gapLeft: return "Gap, left-centre"
            case .gapRight: return "Gap, right-centre"
            case .deepFly: return "Deep fly"
            case .popUp: return "Pop-up"
            case .bunt: return "Bunt"
            case .homeRun: return "Home run"
            }
        }

        /// The scripted balls (everything but `live` and `random`).
        public static var scripted: [Ball] { allCases.filter { $0 != .live && $0 != .random } }

        /// How a scripted ball leaves the spoon: exit speed (the wire's speed), launch angle and spray (degrees, +
        /// toward right field). Nil for `live` and `random`. `SpoonBallPracticeTests` checks each goes where its
        /// name says with real flight on.
        public var launch: Baseball.BallLaunch? {
            switch self {
            case .live, .random: return nil
            case .grounderShort: return .init(speed: 46, launch: 4, spray: -16)
            case .grounderSecond: return .init(speed: 46, launch: 4, spray: 16)
            case .grounderThird: return .init(speed: 34, launch: -2, spray: -34)
            case .grounderFirst: return .init(speed: 34, launch: -2, spray: 34)
            case .comebacker: return .init(speed: 34, launch: -2, spray: 4)
            case .lineLeft: return .init(speed: 46, launch: 22, spray: -28)
            case .lineCentre: return .init(speed: 46, launch: 22, spray: 0)
            case .lineRight: return .init(speed: 46, launch: 22, spray: 28)
            case .gapLeft: return .init(speed: 56, launch: 16, spray: -15)
            case .gapRight: return .init(speed: 56, launch: 16, spray: 15)
            case .deepFly: return .init(speed: 44, launch: 40, spray: 0)
            case .popUp: return .init(speed: 34, launch: 60, spray: -22)
            case .bunt: return .init(speed: 18, launch: -12, spray: -38)
            case .homeRun: return .init(speed: 64, launch: 28, spray: -6)
            }
        }
    }

    public var role: Role
    public var ball: Ball
    public var outs: Int
    /// Runners: bit 0 first, bit 1 second, bit 2 third (like `State.bases`).
    public var runners: Int
    public var balls: Int
    public var strikes: Int

    public init(role: Role = .bat, ball: Ball = .live, outs: Int = 0, runners: Int = 0, balls: Int = 0,
                strikes: Int = 0) {
        self.role = role
        self.ball = ball
        self.outs = min(max(outs, 0), Baseball.outsPerHalf - 1)
        self.runners = runners & 0b111
        self.balls = min(max(balls, 0), Baseball.ballsForWalk - 1)
        self.strikes = min(max(strikes, 0), Baseball.strikesForOut - 1)
    }

    /// "1 out, runner on first, 1-2: grounder to short (you field)".
    public var summary: String {
        let outWords = outs == 1 ? "1 out" : "\(outs) outs"
        return "\(outWords), \(Self.runnerWords(runners)), \(balls)-\(strikes): \(ball.title) (\(role.title.lowercased()))"
    }

    /// "bases empty", "runner on first", "runners on first and third", "bases loaded".
    public static func runnerWords(_ runners: Int) -> String {
        let names = ["first", "second", "third"].enumerated().filter { runners & (1 << $0.offset) != 0 }.map(\.element)
        switch names.count {
        case 0: return "bases empty"
        case 1: return "runner on \(names[0])"
        case 3: return "bases loaded"
        default: return "runners on \(names.joined(separator: " and "))"
        }
    }

    // MARK: The request

    private final class Pending: @unchecked Sendable {
        let lock = NSLock()
        var request: (practice: SpoonBallPractice, player: PlayerID)?
    }
    private static let pending = Pending()

    /// Ask this phone's host to set the situation up on its next tick, for `player` (the person practising). Does
    /// nothing in an App Store build.
    public static func request(_ practice: SpoonBallPractice, for player: PlayerID) {
        guard available else { return }
        pending.lock.lock()
        pending.request = (practice, player)
        pending.lock.unlock()
    }

    /// The waiting request, taken (the host's tick).
    static func takeRequest() -> (practice: SpoonBallPractice, player: PlayerID)? {
        guard available else { return nil }
        pending.lock.lock()
        defer { pending.lock.unlock() }
        let request = pending.request
        pending.request = nil
        return request
    }
}

extension Baseball {
    /// Sets the match up for `practice`, played by `player` (see `SpoonBallPractice`): the half where `player`
    /// bats (or fields), the outs, runners and count, the computer on the other side batting or pitching, nothing
    /// left of the last play, and the aim phase. With a scripted ball the ball is stored for the next pitch
    /// (`practiceBall`), and when the person fields, the pitch is thrown for them at once. Does nothing in a
    /// finished match or for someone not in it.
    static func applyPractice(_ state: inout State, _ practice: SpoonBallPractice, for player: PlayerID) {
        guard !state.finished, let team = state.teams.firstIndex(where: { $0.contains(player) }),
              !state.left.contains(player) else { return }
        let batting = practice.role == .bat ? team : 1 - team
        let fielding = 1 - batting
        let battingSide = present(state.teams[batting], state)
        let fieldingSide = present(state.teams[fielding], state)
        guard !battingSide.isEmpty, !fieldingSide.isEmpty else { return }
        state.half = batting
        state.outs = practice.outs
        state.balls = practice.balls
        state.strikes = practice.strikes
        state.bases = practice.runners
        // The person bats (or pitches); the other job goes to a computer on that side when there is one.
        let bots = state.bots
        let other = { (side: [PlayerID]) in side.first { bots.contains($0) } ?? side.first { $0 != player } ?? side[0] }
        state.batter = practice.role == .bat ? player : other(battingSide)
        state.pitcher = practice.role == .field ? player : other(fieldingSide)
        state.fieldBy = practice.role == .field ? (state.chaseOn ? player : nil) : chooseFieldBy(state)
        state.pitch = nil
        state.call = nil
        state.hit = nil
        state.swing = nil
        state.contactQuality = nil
        state.chance = nil
        state.ifFielded = nil
        state.ifMissed = nil
        state.throwChoice = nil
        state.foulMiss = nil
        state.route = []
        state.steal = nil
        state.stealArm = nil
        state.atBatOver = false
        clearRun(&state)
        // A fresh pitch number, so nothing still on its way for the old pitch counts.
        state.pitchNumber += 1
        var ball = practice.ball
        if ball == .random {
            let scripted = SpoonBallPractice.Ball.scripted
            ball = scripted[Int.random(in: 0..<scripted.count, using: &state.rng)]
        }
        state.practiceBall = ball.launch
        beginPhase(&state, .aim, seconds: aimGameSeconds)
        if practice.role == .field, state.practiceBall != nil {
            // Fielding a scripted ball: no need to pitch it first.
            _ = throwPitch(&state, Aim(kind: .swirl, x: 0, y: 0, accuracy: 1, release: PitchKind.swirl.sweetSpot),
                           accuracy: state.difficulty.tuning.pitchAccuracy)
        }
    }

    /// The scripted ball for this pitch, taken (cleared), or nil when there is none (always, outside practice).
    static func takePracticeBall(_ state: inout State) -> BattedBall? {
        guard let launch = state.practiceBall else { return nil }
        state.practiceBall = nil
        let flight = ballFlight(launch)
        var ball = BattedBall(speed: launch.speed, launch: launch.launch, spray: launch.spray,
                              isFoul: abs(launch.spray) > foulAngle || (state.realFlightOn && flight.isFoul))
        ball.real = state.realFlightOn
        return ball
    }

    /// The contact a scripted ball is hit with: solid, on time, in the middle of the ring.
    static func practiceContact(_ swing: Swing) -> Contact {
        Contact(quality: 0.8, timing: 0, grade: .good, spot: 0, under: 0, side: 0, power: swing.power, height: 0,
                kind: swing.kind)
    }

    /// The swing made for a batter who let a scripted ball's pitch go: right on time, at the ball.
    static func practiceSwing(for pitch: PitchRecord) -> Swing {
        Swing(pitch: pitch.number, time: pitch.plateTime, height: pitch.y, x: pitch.x, kind: .swing)
    }
}
