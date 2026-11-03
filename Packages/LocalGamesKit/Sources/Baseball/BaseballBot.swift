import Foundation
import GameCore
import RealtimeKit

/// Computer player for Spoon Ball. It sees only the public view, like a phone.
///
/// - **Pitching:** after a short think it picks a pitch (weaker bots mostly throw Simmers down the middle; stronger
///   ones mix pitches and work the corners, and waste one just off the plate when ahead in the count) and lets go
///   of the wind-up gauge near the pitch's Perfect band, with a spread that shrinks with skill (so weaker bots
///   hang some and throw some wild).
/// - **Batting:** when a pitch arrives it notes the time (its own clock, just like a phone), decides whether to
///   swing (stronger bots chase fewer balls), then swings at the plate time plus a timing error, with the spoon
///   ring placed on the ball's crossing point plus an error, and a power that grow with skill. Fast and
///   well-thrown pitches are harder for it too. The swing goes through the same validation as a person's. A
///   pitch it lets go is taken once it has passed.
public struct BaseballBot: GameBot {
    public typealias Game = Baseball

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG

    /// The aim phase being planned (keyed by the last pitch number) and when to throw.
    private var aimFor: Int?
    private var throwAt: TimeInterval = 0
    private var plannedAim: Baseball.Aim?

    /// The pitch being batted: when it arrived and the plan for it.
    private var batFor: Int?
    private var pitchArrived: TimeInterval = 0
    private var swingAt: TimeInterval?
    private var swingHeight: Double = 0
    private var swingX: Double = 0
    private var swingPower: Double = 0.6
    private var done = false

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        self.rng = GameRNG(seed: seed)
    }

    // MARK: Skill knobs

    /// Spread (seconds) of the bot's swing timing at a 1 second pitch (faster pitches tighten the window, so
    /// the same spread misses more).
    var timingSpread: Double { skill.scaled(weakest: 0.15, strongest: 0.045) }
    /// Spread (zone units) of its spoon ring, up and down and side to side.
    var heightSpread: Double { skill.scaled(weakest: 0.4, strongest: 0.12) }
    var sideSpread: Double { skill.scaled(weakest: 0.5, strongest: 0.15) }
    /// Chance to swing at a strike, and to chase a ball.
    var swingAtStrikes: Double { skill.scaled(weakest: 0.7, strongest: 0.9) }
    var chaseRate: Double { skill.scaled(weakest: 0.45, strongest: 0.12) }
    /// Spread of where it lets go of the wind-up gauge around the Perfect band's centre.
    var releaseSpread: Double { skill.scaled(weakest: 0.17, strongest: 0.045) }

    public mutating func act(_ ctx: BotContext<Baseball>) -> BotDecision<Baseball.Action> {
        let view = ctx.publicView
        guard !view.finished else { return .wait }
        switch view.phase {
        case .aim where view.pitcher == me:
            if aimFor != view.pitchNumber {
                aimFor = view.pitchNumber
                throwAt = ctx.now + Double.random(in: 0.9...2.0, using: &rng)
                plannedAim = chooseAim(view)
            }
            guard ctx.now >= throwAt, let aim = plannedAim else { return .wait }
            plannedAim = nil
            return .play(.pitch(aim))
        case .pitch where view.batter == me:
            guard let pitch = view.pitch else { return .wait }
            if batFor != pitch.number {
                batFor = pitch.number
                pitchArrived = ctx.now
                done = false
                planSwing(pitch, view: view)
            }
            guard !done else { return .wait }
            let t = ctx.now - pitchArrived
            if let at = swingAt {
                guard t >= at else { return .wait }
                done = true
                return .play(.swing(Baseball.Swing(pitch: pitch.number, time: t, height: swingHeight,
                                                   power: swingPower, x: swingX)))
            }
            guard t >= pitch.plateTime + 0.25 else { return .wait }
            done = true
            return .play(.take(pitch.number))
        default:
            return .wait
        }
    }

    private mutating func chooseAim(_ view: Baseball.PublicView) -> Baseball.Aim {
        let r = Double.random(in: 0..<1, using: &rng)
        let kind: Baseball.PitchKind
        if skill.level < 0.3 {
            kind = r < 0.6 ? .simmer : r < 0.85 ? .swirl : .sizzler
        } else {
            kind = r < 0.38 ? .sizzler : r < 0.7 ? .swirl : .simmer
        }
        let corner = skill.scaled(weakest: 0.15, strongest: 0.75)
        var x = Double.random(in: -corner...corner, using: &rng)
        var y = Double.random(in: -corner...corner, using: &rng)
        // Ahead in the count, a smart pitcher wastes one just off the plate.
        if view.strikes > view.balls, Double.random(in: 0..<1, using: &rng) < skill.scaled(weakest: 0, strongest: 0.5) {
            x = (x >= 0 ? 1 : -1) * 1.25
            y = Double.random(in: -1.3...0.2, using: &rng)
        }
        // Weaker bots tend to let go a touch early (hanging it) rather than boil over.
        let lean = skill.scaled(weakest: -0.04, strongest: 0)
        let release = min(max(kind.sweetSpot + lean + gaussian() * releaseSpread, 0), 1)
        return BaseballClient.aim(kind: kind, target: Vec2(x, y), release: release)
    }

    private mutating func planSwing(_ pitch: Baseball.PitchRecord, view: Baseball.PublicView) {
        let swings = pitch.isStrike
            ? Double.random(in: 0..<1, using: &rng) < swingAtStrikes
                || view.strikes == Baseball.strikesForOut - 1 && skill.level > 0.5
            : Double.random(in: 0..<1, using: &rng) < chaseRate
        guard swings else {
            swingAt = nil
            return
        }
        // A quicker pitch gives less time to read, and a big break is harder to follow.
        let read = (1.45 - 0.45 * pitch.flight) * (pitch.breakScale > 1 ? 1.15 : 1)
        swingAt = max(Baseball.windup + 0.1, pitch.plateTime + gaussian() * timingSpread * read)
        swingHeight = min(max(pitch.y + gaussian() * heightSpread * read, -Baseball.batLimit), Baseball.batLimit)
        swingX = min(max(pitch.x + gaussian() * sideSpread * read, -Baseball.batLimit), Baseball.batLimit)
        swingPower = min(1, max(0, skill.scaled(weakest: 0.45, strongest: 0.8) + Double.random(in: -0.2...0.2, using: &rng)))
    }

    /// Roughly normal noise with unit spread (sum of uniforms).
    private mutating func gaussian() -> Double {
        var sum = 0.0
        for _ in 0..<4 { sum += Double.random(in: -1...1, using: &rng) }
        return sum * 0.866
    }
}

extension Baseball: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> BaseballBot {
        BaseballBot(me: me, skill: skill, seed: seed)
    }

    public static var botSupport: BotSupport { BotSupport(opponents: 1...3, defaultOpponents: 1) }
}
