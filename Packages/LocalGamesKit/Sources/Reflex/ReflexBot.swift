import Foundation
import GameCore

/// Computer player for Reflex. It plays every micro-game from the public view alone, the way a person reads the
/// screen, and answers with `Action.timed` after a human-like reaction time:
///
/// - **Green Light:** taps after a reaction time (about 0.75 s at level 0, 0.24 s at expert); weaker bots sometimes
///   jump the gun while the light is still red.
/// - **Odd One Out, Quick Math, Colour Word:** finds the answer after a "looking" time that shrinks with skill, and
///   sometimes picks wrong (a neighbouring picture, a near-miss sum, the colour the word *says*).
/// - **Simon:** waits for the sequence to finish, then enters it at a per-colour pace; weaker bots misremember a
///   colour more often, especially in long sequences, and are out as soon as their entry goes wrong.
/// - **Tap Frenzy:** taps at a steady rate (about 4 taps a second at level 0, 9.5 at expert) and reports its count
///   every `Reflex.frenzyBatchInterval`, like a phone.
///
/// Every reaction time is drawn from a normal distribution whose mean and spread fall as `skill` rises, and is
/// measured from the moment the round went live in the bot's own view, exactly as a phone measures it. Plans are
/// made once per stage, so other players' answers arriving meanwhile never change what the bot does.
public struct ReflexBot: GameBot {
    public typealias Game = Reflex

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG

    /// The plan for the current stage.
    private var plan: Plan?
    /// Mirrors the driver's thinking clock: when the decision now waiting started (see `schedule(_:at:now:)`).
    private var thinkingSince: TimeInterval?
    /// When the decision now waiting is due.
    private var dueAt: TimeInterval?

    private struct Plan: Sendable {
        /// `PublicView.stage` this plan belongs to.
        var stage: Int
        /// When the bot first saw this stage (for a live stage: when the round went live on its screen).
        var seenAt: TimeInterval
        /// What to send and when (absolute bot-clock time); nil = nothing to do this stage.
        var action: Reflex.Action?
        var dueAt: TimeInterval
        /// Tap Frenzy: taps per second this round.
        var tapRate: Double = 0
    }

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        self.rng = GameRNG(seed: seed)
    }

    // MARK: - Skill

    /// Mean reaction time to the green light, in seconds.
    public var greenLightReaction: Double { skill.scaled(weakest: 0.75, strongest: 0.24) }
    /// Chance of tapping while the light is still red.
    public var falseStartChance: Double { skill.scaled(weakest: 0.16, strongest: 0) }
    /// Tap Frenzy taps per second.
    public var tapRate: Double { skill.scaled(weakest: 4.0, strongest: 9.5) }

    /// Mean seconds to find the answer in each puzzle micro-game.
    func meanSolveTime(_ game: Reflex.MicroGame, simonLength: Int = 5) -> Double {
        switch game {
        case .greenLight: return greenLightReaction
        case .oddOneOut: return skill.scaled(weakest: 3.4, strongest: 0.85)
        case .quickMath: return skill.scaled(weakest: 3.2, strongest: 0.8)
        case .colourWord: return skill.scaled(weakest: 2.3, strongest: 0.6)
        case .simon:
            let start = skill.scaled(weakest: 0.9, strongest: 0.3)
            let perPad = skill.scaled(weakest: 0.6, strongest: 0.21)
            return start + perPad * Double(simonLength)
        case .tapFrenzy: return 0
        }
    }

    /// Chance of a wrong answer in each micro-game.
    func mistakeChance(_ game: Reflex.MicroGame, simonLength: Int = 5) -> Double {
        switch game {
        case .greenLight: return falseStartChance
        case .oddOneOut: return skill.scaled(weakest: 0.22, strongest: 0.01)
        case .quickMath: return skill.scaled(weakest: 0.26, strongest: 0.01)
        case .colourWord: return skill.scaled(weakest: 0.32, strongest: 0.02)
        case .simon:
            // Longer sequences are harder to hold in mind.
            let base = skill.scaled(weakest: 0.30, strongest: 0.01)
            return min(0.9, base * (1 + 0.25 * Double(max(0, simonLength - 4))))
        case .tapFrenzy: return 0
        }
    }

    // MARK: - Acting

    public mutating func act(_ context: BotContext<Reflex>) -> BotDecision<Reflex.Action> {
        let view = context.publicView
        let now = context.now
        guard view.phase == .play, context.privateView.status == .waiting,
              view.scoreboard.contains(where: { $0.player == me }), let challenge = view.challenge else {
            return idle()
        }
        if plan?.stage != view.stage {
            plan = makePlan(view: view, challenge: challenge, now: now)
        }
        guard var current = plan else { return idle() }

        if case .tapFrenzy = challenge {
            guard view.isLive else { return idle() }
            // Batches every `frenzyBatchInterval`, the last one at the end of the 5 s window.
            let window = view.phaseDuration ?? Reflex.MicroGame.tapFrenzy.playSeconds
            let interval = Reflex.frenzyBatchInterval
            let elapsed = max(0, now - current.seenAt)
            guard elapsed < window else { return idle() }
            // The small nudge keeps a batch that was just sent (at exactly k × interval) from being sent again.
            let batch = ((elapsed + 1e-6) / interval).rounded(.down) + 1
            let due = current.seenAt + min(window, batch * interval)
            let tapping = max(0, due - current.seenAt - 0.15)       // a moment to get the thumb going
            let count = min(Reflex.maxFrenzyTaps, max(context.privateView.taps + 1, Int(current.tapRate * tapping)))
            current.dueAt = due
            plan = current
            return schedule(.tapProgress(count), at: due, now: now)
        }

        guard let action = current.action else { return idle() }
        return schedule(action, at: current.dueAt, now: now)
    }

    /// Decides once per stage what to do and when.
    private mutating func makePlan(view: Reflex.PublicView, challenge: Reflex.Challenge, now: TimeInterval) -> Plan {
        var plan = Plan(stage: view.stage, seenAt: now, action: nil, dueAt: now)
        switch challenge {
        case .greenLight:
            if view.isLive {
                let reaction = reactionTime(mean: greenLightReaction, floor: 0.16)
                plan.action = .timed(.tap, reaction: reaction)
                plan.dueAt = now + reaction
            } else if chance(falseStartChance) {
                // Jumps the gun at some point during the red light (the light may turn green first).
                let early = Double.random(in: 0.5...3.0, using: &rng)
                plan.action = .timed(.tap, reaction: early)
                plan.dueAt = now + early
            }

        case let .oddOneOut(grid):
            guard view.isLive else { break }
            let cells = grid.cells
            // The picture that differs from the rest, read off the grid like a player would.
            let odd = cells.indices.first { i in cells.filter { $0 == cells[i] }.count == 1 } ?? grid.oddIndex
            var pick = odd
            if chance(mistakeChance(.oddOneOut)) {
                // A near miss: a neighbouring picture.
                let row = odd / Reflex.gridColumns, col = odd % Reflex.gridColumns
                let near = cells.indices.filter { i in
                    i != odd && abs(i / Reflex.gridColumns - row) <= 1 && abs(i % Reflex.gridColumns - col) <= 1
                }
                pick = rng.element(of: near) ?? (odd + 1) % Reflex.gridCellCount
            }
            plan = timedPlan(plan, .choose(pick), game: .oddOneOut, now: now)

        case let .quickMath(question, options, _):
            guard view.isLive, let answer = Self.solve(question), let right = options.firstIndex(of: answer) else { break }
            var pick = right
            if chance(mistakeChance(.quickMath)) {
                // The closest wrong option: a slip of one or two.
                let wrong = options.indices.filter { $0 != right }
                pick = wrong.min { abs(options[$0] - answer) < abs(options[$1] - answer) } ?? right
            }
            plan = timedPlan(plan, .choose(pick), game: .quickMath, now: now)

        case let .colourWord(card):
            guard view.isLive, let right = card.options.firstIndex(of: card.ink) else { break }
            var pick = right
            if chance(mistakeChance(.colourWord)) {
                // The classic trap: tapping the colour the word says.
                pick = card.options.firstIndex(of: card.word) ?? (right + 1) % card.options.count
            }
            plan = timedPlan(plan, .choose(pick), game: .colourWord, now: now)

        case let .simon(sequence):
            guard view.isLive, !sequence.isEmpty else { break }
            var entry = sequence
            if chance(mistakeChance(.simon, simonLength: sequence.count)) {
                // Misremembers one colour; the phone sends as soon as the entry goes wrong.
                let slot = rng.int(in: 0...(sequence.count - 1))
                let wrong = (sequence[slot] + rng.int(in: 1...(Reflex.simonPadCount - 1))) % Reflex.simonPadCount
                entry = Array(sequence.prefix(slot)) + [wrong]
            }
            let fraction = Double(entry.count) / Double(sequence.count)
            let mean = meanSolveTime(.simon, simonLength: sequence.count) * max(0.35, fraction)
            let reaction = min(reactionTime(mean: mean, floor: 0.4), Reflex.MicroGame.simon.playSeconds - 1)
            plan.action = .timed(.sequence(entry), reaction: reaction)
            plan.dueAt = now + reaction

        case .tapFrenzy:
            plan.tapRate = max(1, tapRate * Double.random(in: 0.9...1.08, using: &rng))
        }
        return plan
    }

    private mutating func timedPlan(_ plan: Plan, _ action: Reflex.Action, game: Reflex.MicroGame,
                                    now: TimeInterval) -> Plan {
        var plan = plan
        let reaction = min(reactionTime(mean: meanSolveTime(game), floor: 0.3), game.playSeconds - 0.6)
        plan.action = .timed(action, reaction: reaction)
        plan.dueAt = now + reaction
        return plan
    }

    // MARK: - Helpers

    /// A normally distributed reaction time around `mean` (spread 30% of the mean at level 0, 15% at expert),
    /// never below `floor`.
    private mutating func reactionTime(mean: Double, floor: Double) -> Double {
        let spread = mean * skill.scaled(weakest: 0.30, strongest: 0.15)
        let u1 = max(Double.random(in: 0..<1, using: &rng), 1e-9)
        let u2 = Double.random(in: 0..<1, using: &rng)
        let z = (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
        let value = mean + spread * max(-2.5, min(2.5, z))
        return (max(floor, max(Reflex.minReaction, value)) * 100).rounded() / 100
    }

    private mutating func chance(_ p: Double) -> Bool {
        p > 0 && Double.random(in: 0..<1, using: &rng) < p
    }

    /// Sends `action` at the absolute time `due`. The driver counts a decision's delay from when the bot started
    /// on it, and a re-decision (for example after another player's answer) does not restart that clock, so the
    /// delay is measured from the same start the driver uses.
    private mutating func schedule(_ action: Reflex.Action, at due: TimeInterval, now: TimeInterval) -> BotDecision<Reflex.Action> {
        if let pending = dueAt, pending <= now { thinkingSince = nil }       // that decision has been sent
        let since = thinkingSince ?? now
        thinkingSince = since
        dueAt = due
        return .play(action, after: max(0, due - since))
    }

    private mutating func idle() -> BotDecision<Reflex.Action> {
        thinkingSince = nil
        dueAt = nil
        return .wait
    }

    /// The answer to a Quick Math question such as "7 × 3".
    static func solve(_ question: String) -> Int? {
        let parts = question.split(separator: " ")
        guard parts.count == 3, let a = Int(parts[0]), let b = Int(parts[2]),
              let op = Reflex.MathOperator(rawValue: String(parts[1])) else { return nil }
        return op.apply(a, b)
    }
}

extension Reflex: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> ReflexBot {
        ReflexBot(me: me, skill: skill, seed: seed)
    }
}
