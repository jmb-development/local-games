import Foundation
import GameCore

/// Computer player for Werewolf.
///
/// Bots can't talk, so they play the parts of the game that happen on the phone, from what their seat may see:
/// the public log (deaths with revealed roles, and each day's open vote record, which they remember) and their
/// private view (their role, fellow werewolves and pack votes, the Seer's results, the Doctor's last pick).
///
/// - Village bots score suspicion from the vote record: voting for someone later revealed as a werewolf earns
///   trust, voting for revealed villagers earns suspicion, the targets of trusted voters (and of a dead Seer)
///   become suspects, and a night victim's own past votes point at their likely killers. With nothing to go on,
///   village bots agree on the same arbitrary computer player (a shared tie-break), which is how a quiet village
///   still gets a vote through. The Seer checks its prime suspects and votes for any werewolf it found; the Doctor
///   protects itself or the most trusted player.
/// - Werewolf bots agree on a victim (they follow a human werewolf's pick, else the earliest werewolf's), prefer
///   victims who have been voting against the pack, and by day join the village's likely target unless it is one
///   of their own.
///
/// Strength (`BotSkill.level`, continuous): how much noise blurs the suspicion scores, how often the bot forgets a
/// day's vote record, how often it votes or picks at random, and how often it skips a vote. Bots take a few
/// seconds over every choice, like people reading their phones, and act faster when at most one living player
/// is a person (nobody is talking, so there is nothing to wait for).
public struct WerewolfBot: GameBot {
    public typealias Game = Werewolf

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG
    /// Seat order with who is a computer (from `makeBot`; refreshed from every context).
    private var players: [PlayerInfo]

    /// Remembered vote records, by day.
    private(set) var tallies: [Int: Werewolf.VoteTally] = [:]
    private var talliesSeen: Set<Int> = []
    /// This phase's considered choice, so later view changes (others acting) don't re-roll it.
    private var plan: (serial: Int, action: Werewolf.Action, delay: TimeInterval)?

    /// Size of the random blur on suspicion scores.
    var noise: Double { skill.scaled(weakest: 1.8, strongest: 0.02) }
    /// Chance of a random (but legal) vote or night pick.
    var randomChance: Double { skill.scaled(weakest: 0.5, strongest: 0) }
    /// Chance of remembering a day's vote record.
    var recall: Double { skill.scaled(weakest: 0.35, strongest: 1) }

    public init(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) {
        self.me = me
        self.players = players
        self.skill = skill
        self.rng = GameRNG(seed: seed)
    }

    public mutating func act(_ context: BotContext<Werewolf>) -> BotDecision<Werewolf.Action> {
        players = context.players
        let view = context.publicView, mine = context.privateView
        remember(view)
        guard view.winner == nil, view.phase != .gameOver, let role = mine.role, !mine.isDead else { return .wait }
        // With at most one living person nobody is talking, so waiting long only makes the person sit idle.
        let quiet = view.living.filter { !isBot($0) }.count <= 1

        switch view.phase {
        case .roleReveal:
            guard !mine.hasActed else { return .wait }
            return planned(view, .ready, delay: Double.random(in: quiet ? 1.5...3 : 2...6, using: &rng))
        case .night:
            if role == .werewolf, mine.hasActed { return followPack(view, mine) }
            guard !mine.hasActed, !mine.allowedTargets.isEmpty else { return .wait }
            if plan?.serial != view.phaseSerial || !stillValid(plan?.action, mine) {
                let target = nightPick(view, mine, role: role)
                let delay = quiet ? Double.random(in: 2...6, using: &rng)
                    : role == .villager ? Double.random(in: 3...12, using: &rng)
                                        : Double.random(in: 4...11, using: &rng)
                plan = (view.phaseSerial, .pick(target), delay)
            }
            // A werewolf still deciding switches to a packmate's pick as soon as one appears.
            if role == .werewolf, let lead = packLead(view, mine), let plan, plan.action != .pick(lead.target) {
                return .play(.pick(lead.target), after: min(plan.delay, Double.random(in: 2...4, using: &rng)))
            }
            return plan.map { .play($0.action, after: $0.delay) } ?? .wait
        case .discussion:
            // Nobody to talk to: a computer host calls the vote when every other living player is a computer too.
            guard view.hostID == me, view.living.allSatisfy({ $0 == me || isBot($0) }) else { return .wait }
            return planned(view, .endDiscussion, delay: Double.random(in: 4...8, using: &rng))
        case .voting:
            guard !mine.hasActed, !mine.allowedTargets.isEmpty else { return .wait }
            if plan?.serial != view.phaseSerial || !stillValid(plan?.action, mine) {
                let target = dayVote(view, mine, role: role)
                plan = (view.phaseSerial, .vote(target), Double.random(in: quiet ? 1.5...5 : 4...15, using: &rng))
            }
            return plan.map { .play($0.action, after: $0.delay) } ?? .wait
        case .dawn, .verdict, .gameOver:
            return .wait
        }
    }

    /// False when the planned pick or vote names someone who can no longer be chosen (they left, or died).
    private func stillValid(_ action: Werewolf.Action?, _ mine: Werewolf.PrivateView) -> Bool {
        switch action {
        case let .pick(target?)?, let .vote(target?)?: return mine.allowedTargets.contains(target)
        default: return true
        }
    }

    private mutating func planned(_ view: Werewolf.PublicView, _ action: Werewolf.Action,
                                  delay: TimeInterval) -> BotDecision<Werewolf.Action> {
        if plan?.serial != view.phaseSerial { plan = (view.phaseSerial, action, delay) }
        return plan.map { .play($0.action, after: $0.delay) } ?? .wait
    }

    // MARK: - Night

    mutating func nightPick(_ view: Werewolf.PublicView, _ mine: Werewolf.PrivateView, role: Werewolf.Role) -> PlayerID? {
        let allowed = mine.allowedTargets
        if skill.blunders(&rng, weakest: randomChance, strongest: 0) { return rng.element(of: allowed) }
        let scores = noisy(villageScores(view))
        switch role {
        case .werewolf:
            if let lead = packLead(view, mine) { return lead.target }
            return best(allowed) { threat(of: $0, view: view, scores: scores, wolves: mine.fellowWolves + [me]) }
        case .seer:
            let checked = Set(mine.seerResults.map(\.target))
            let fresh = allowed.filter { !checked.contains($0) }
            return best(fresh.isEmpty ? allowed : fresh) { scores[$0] ?? 0 }
        case .doctor:
            if allowed.contains(me), Double.random(in: 0..<1, using: &rng) < 0.35 { return me }
            let others = allowed.filter { $0 != me }
            return best(others.isEmpty ? allowed : others) { -(scores[$0] ?? 0) }
        case .villager:
            return best(allowed) { scores[$0] ?? 0 }
        }
    }

    /// How much the pack wants `player` gone: trusted village players and those who keep voting for werewolves.
    func threat(of player: PlayerID, view: Werewolf.PublicView, scores: [PlayerID: Double], wolves: [PlayerID]) -> Double {
        var t = -(scores[player] ?? 0)
        for tally in tallies.values {
            for entry in tally.entries where wolves.contains(entry.player) && entry.voters.contains(player) { t += 0.6 }
        }
        // Nobody enjoys sitting out a whole game: the pack goes after people a little less without a reason.
        if !isBot(player) { t -= 0.4 }
        return t
    }

    /// The pick this werewolf should follow: a human packmate's vote first, else the earliest-seated werewolf's.
    func packLead(_ view: Werewolf.PublicView, _ mine: Werewolf.PrivateView) -> (wolf: PlayerID, target: PlayerID)? {
        let votes = mine.packVotes.compactMap { v in
            v.target.flatMap { mine.allowedTargets.contains($0) ? (wolf: v.wolf, target: $0) : nil }
        }
        let order = players.map(\.id)
        let seated = votes.sorted { (order.firstIndex(of: $0.wolf) ?? .max) < (order.firstIndex(of: $1.wolf) ?? .max) }
        if let human = seated.first(where: { !isBot($0.wolf) && $0.wolf != me }) { return human }
        return seated.first { $0.wolf != me }.flatMap { lead in
            // Already voted ourselves and we sit earlier: we are the lead.
            if let mineVote = seated.first(where: { $0.wolf == me }),
               (order.firstIndex(of: me) ?? .max) < (order.firstIndex(of: lead.wolf) ?? .max) { return mineVote }
            return lead
        }
    }

    /// After voting, a werewolf moves its vote to the pack's lead so the pack agrees (deterministic, so two bots
    /// never swap back and forth).
    mutating func followPack(_ view: Werewolf.PublicView, _ mine: Werewolf.PrivateView) -> BotDecision<Werewolf.Action> {
        guard let lead = packLead(view, mine), lead.wolf != me, lead.target != mine.myChoice else { return .wait }
        return .play(.pick(lead.target), after: BotThinkTime.delay(1.5...3.5, using: &rng))
    }

    // MARK: - Day

    mutating func dayVote(_ view: Werewolf.PublicView, _ mine: Werewolf.PrivateView, role: Werewolf.Role) -> PlayerID? {
        let allowed = mine.allowedTargets
        if skill.blunders(&rng, weakest: 0.25, strongest: 0) { return nil }       // can't make up their mind
        if skill.blunders(&rng, weakest: randomChance, strongest: 0) { return rng.element(of: allowed) }

        if role == .werewolf {
            let pack = Set(mine.fellowWolves + [me])
            let village = villageScores(view)
            // Where the village is heading (its own view of things, without our blur).
            let likely = best(view.living.filter { $0 != me }) { village[$0] ?? 0 }
            if let likely, !pack.contains(likely), allowed.contains(likely) { return likely }
            let scores = noisy(village)
            return best(allowed.filter { !pack.contains($0) }) { scores[$0] ?? 0 }
        }

        var scores = noisy(villageScores(view))
        if role == .seer {
            for result in mine.seerResults { scores[result.target, default: 0] += result.isWerewolf ? 100 : -100 }
        }
        let candidates = allowed.filter { (scores[$0] ?? 0) > -50 }
        return best(candidates.isEmpty ? allowed : candidates) { scores[$0] ?? 0 }
    }

    // MARK: - Reasoning

    /// Suspicion of every living player from public information only (higher = more likely a werewolf), plus a
    /// tiny shared tie-break so village bots with nothing to go on still agree, preferring computer players.
    func villageScores(_ view: Werewolf.PublicView) -> [PlayerID: Double] {
        var score: [PlayerID: Double] = [:]
        let revealed = Dictionary(view.dead.map { ($0.player, $0.role) }, uniquingKeysWith: { a, _ in a })
        let days = tallies.keys.sorted()

        for day in days {
            guard let tally = tallies[day] else { continue }
            for entry in tally.entries {
                guard let role = revealed[entry.player] else { continue }
                if role == .werewolf {
                    for v in entry.voters { score[v, default: 0] -= 1.0 }
                    for other in tally.entries where other.player != entry.player {
                        for v in other.voters { score[v, default: 0] += 0.5 }
                    }
                    for v in tally.skipped { score[v, default: 0] += 0.3 }
                } else {
                    let weight = entry.player == tally.eliminated ? 0.5 : 0.3
                    for v in entry.voters { score[v, default: 0] += weight }
                }
            }
        }
        // Trusted voters (and a dead Seer above all) were probably voting for werewolves.
        let base = score
        for day in days {
            guard let tally = tallies[day] else { continue }
            for entry in tally.entries where revealed[entry.player] == nil {
                for v in entry.voters {
                    if revealed[v] == .seer { score[entry.player, default: 0] += 1.5 }
                    else if let b = base[v], b < 0 { score[entry.player, default: 0] += 0.4 * -b }
                }
            }
        }
        // A night victim was village; whoever they voted against may be why they were killed.
        for death in view.dead where death.cause == .killed {
            for day in days {
                for entry in tallies[day]?.entries ?? [] where entry.voters.contains(death.player) {
                    score[entry.player, default: 0] += 0.35
                }
            }
        }

        var result: [PlayerID: Double] = [:]
        for p in view.living where p != me {
            result[p] = (score[p] ?? 0) + Self.tieBreak(p, round: view.round) * 0.05 + (isBot(p) ? 0.06 : 0)
        }
        return result
    }

    private mutating func noisy(_ scores: [PlayerID: Double]) -> [PlayerID: Double] {
        var out = scores
        for key in scores.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            out[key, default: 0] += Double.random(in: -1...1, using: &rng) * noise
        }
        return out
    }

    /// The candidate with the highest value (first in order on ties), or nil when there is none.
    private func best(_ candidates: [PlayerID], by value: (PlayerID) -> Double) -> PlayerID? {
        var top: (PlayerID, Double)?
        for c in candidates {
            let v = value(c)
            if top == nil || v > top!.1 { top = (c, v) }
        }
        return top?.0
    }

    private func isBot(_ id: PlayerID) -> Bool {
        players.first { $0.id == id }?.isBot ?? BotRoster.isBotID(id)
    }

    /// A stable number in 0..<1 for a player and a round (FNV-1a; `hashValue` differs between launches).
    static func tieBreak(_ id: PlayerID, round: Int) -> Double {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in Array(id.rawValue.utf8) + [UInt8(truncatingIfNeeded: round)] {
            h ^= UInt64(byte)
            h = h &* 0x100_0000_01b3
        }
        return Double(h % 10_000) / 10_000
    }

    /// Stores each day's vote record the first time it is shown (a weaker bot sometimes doesn't take it in).
    private mutating func remember(_ view: Werewolf.PublicView) {
        guard let tally = view.tally, !talliesSeen.contains(tally.day) else { return }
        talliesSeen.insert(tally.day)
        if recall >= 1 || Double.random(in: 0..<1, using: &rng) < recall { tallies[tally.day] = tally }
    }
}

extension Werewolf: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> WerewolfBot {
        WerewolfBot(me: me, players: players, skill: skill, seed: seed)
    }

    /// Three to seven computer players; five by default (six players: two werewolves, a Seer and a Doctor).
    public static var botSupport: BotSupport { BotSupport(opponents: 3...7, defaultOpponents: 5, adaptsLevel: false) }
}
