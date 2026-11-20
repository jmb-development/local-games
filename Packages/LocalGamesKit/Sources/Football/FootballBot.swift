import Foundation
import GameCore
import RealtimeKit

/// Computer player for `Football`. Every host tick it reads the public snapshot (what any phone sees), finds the
/// figurine it controls and asks `FootballBrain` what to do, refreshing that plan every `reaction` seconds. It sends
/// what a phone sends: the numbered `.input` stick (on change and on the heartbeat) and button actions.
///
/// Like a person, it switches to its computer-run teammate when that one is much better placed to defend, and
/// it charges a shot (`.shootStart`, holding for the brain's chosen time, `.shoot`) rather than kicking at once.
/// Skill also sets its reaction time, on top of the brain's own skill knobs.
public struct FootballBot: GameBot {
    public typealias Game = Football

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG
    private var sender = FootballInputSender()
    private var plan: Vec2 = .zero
    private var nextThink: TimeInterval = 0
    private var lastSwitch: TimeInterval = -10
    private var lastTackle: TimeInterval = -10
    /// A shot being charged: when it started, how long to hold and where to aim.
    private var charging: (since: TimeInterval, hold: Double, u: Double, v: Double)?
    /// Who had the ball at the last look, and since when (so a fresh carrier gets the brain's tackle grace).
    private var seenOwner: Int?
    private var seenOwnerSince: TimeInterval = 0

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        self.rng = GameRNG(seed: seed)
    }

    /// Seconds between decisions.
    var reaction: Double { skill.scaled(weakest: 0.3, strongest: 0.07) }

    public mutating func act(_ ctx: BotContext<Football>) -> BotDecision<Football.Action> {
        let view = ctx.publicView
        let now = ctx.now
        guard view.phase != .finished, let f = view.figure(controlledBy: me) else { return .wait }
        if view.ball.owner != seenOwner {
            seenOwner = view.ball.owner
            seenOwnerSince = now
        }
        guard view.phase == .play else {
            charging = nil
            return send(.zero, extra: [], at: now)
        }
        var extra: [Football.Action] = []

        if let shot = charging {
            if view.ball.owner != f || (view.aim == nil && now - shot.since > 0.4) {
                charging = nil   // tackled, or the host already let it go
            } else if now - shot.since >= shot.hold {
                charging = nil
                return send(.zero, extra: [.shoot(u: shot.u, v: shot.v)], at: now)
            } else {
                return send(.zero, extra: [], at: now)
            }
        }

        if now >= nextThink {
            nextThink = now + reaction * Double.random(in: 0.8...1.2, using: &rng)
            var pitch = FootballBrain.Pitch(view: view)
            pitch.ownerHeld = now - seenOwnerSince
            let intent = FootballBrain.think(pitch, me: f, skill: skill.level, rng: &rng)
            plan = intent.stick
            let mine = view.figures[f]
            let mate = Football.teammate(of: f)
            if view.ball.owner == f {
                if intent.pass {
                    extra.append(intent.lob ? .lob : .pass)
                } else if let shot = intent.shot {
                    extra.append(.shootStart)
                    charging = (now, Double(shot.hold) * Football.dt, shot.u, shot.v)
                    extra.append(.aim(u: shot.u, v: shot.v))
                }
            } else {
                if intent.tackle, !mine.isBusy, now - lastTackle > 0.6 {
                    extra.append(intent.slide ? .slide : .tackle)
                    lastTackle = now
                } else if intent.wantsSwitch, view.figures[mate].controller == nil, !view.figures[mate].isBusy,
                          now - lastSwitch > 1.2 {
                    extra.append(.switchPlayer)
                    lastSwitch = now
                }
            }
        }
        return send(plan, extra: extra, at: now)
    }

    private mutating func send(_ stick: Vec2, extra: [Football.Action], at now: TimeInterval) -> BotDecision<Football.Action> {
        var actions: [Football.Action] = []
        if let input = sender.action(stick: stick, at: now) { actions.append(input) }
        actions += extra
        return actions.isEmpty ? .wait : BotDecision(actions: actions)
    }
}

extension Football: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> FootballBot {
        FootballBot(me: me, skill: skill, seed: seed)
    }

    /// One to three computer players (default: a 1v1, each with a computer-run helper). The level adapts as
    /// usual; with three, one computer player is on your team.
    public static var botSupport: BotSupport {
        BotSupport(opponents: 1...3, defaultOpponents: 1)
    }
}
