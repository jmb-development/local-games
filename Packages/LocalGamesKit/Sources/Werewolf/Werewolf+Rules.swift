import Foundation
import GameCore

extension Werewolf {
    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from: player):
            try validate(action, from: player, in: state)
            return apply(action, from: player, to: &state)
        case let .tick(elapsed):
            return tick(&state, elapsed: elapsed)
        case let .playerLeft(player):
            return playerLeft(player, state: &state)
        }
    }

    // MARK: - Validation (never mutates)

    static func validate(_ action: Action, from player: PlayerID, in state: State) throws {
        if case .startClock = action {
            // Automatic and idempotent: never toast an error at a real player for it (not even after the end).
            guard state.roles[player] != nil else { throw GameError.unknownPlayer }
            return
        }
        guard state.winner == nil, state.phase != .gameOver else { throw GameError.gameOver }
        guard let role = state.roles[player] else { throw GameError.unknownPlayer }
        switch action {
        case .ready:
            guard state.phase == .roleReveal else { throw GameError("The game has already moved on") }
            guard state.alive.contains(player) else { throw deadError }
        case let .pick(target):
            guard state.phase == .night else { throw GameError("You can only choose at night") }
            guard state.alive.contains(player) else { throw deadError }
            if state.nightPicks[player] != nil && role != .werewolf {
                throw GameError("You already made your choice tonight")
            }
            if let target { try validateNightTarget(target, role: role, player: player, in: state) }
        case .endDiscussion:
            guard state.phase == .discussion else { throw GameError("There's no discussion to end right now") }
            guard player == state.hostID else { throw GameError("Only the host can call the vote") }
        case .startClock:
            return
        case let .vote(target):
            guard state.phase == .voting else { throw GameError("Voting hasn't started yet") }
            guard state.alive.contains(player) else { throw deadError }
            guard state.votes[player] == nil else { throw GameError("You already voted") }
            if let target {
                try validateLiving(target, in: state)
                guard target != player else { throw GameError("You can't vote for yourself") }
            }
        }
    }

    static let deadError = GameError("You're out, and players who are dead can only watch")

    private static func validateLiving(_ target: PlayerID, in state: State) throws {
        guard state.roles[target] != nil else { throw GameError("That player isn't in this game") }
        guard state.alive.contains(target) else { throw GameError("\(name(state, target)) is already dead") }
    }

    private static func validateNightTarget(_ target: PlayerID, role: Role, player: PlayerID, in state: State) throws {
        try validateLiving(target, in: state)
        switch role {
        case .werewolf:
            guard state.roles[target] != .werewolf else { throw GameError("You can't attack a fellow werewolf") }
        case .seer:
            guard target != player else { throw GameError("You already know your own role") }
        case .doctor:
            guard target != state.lastDoctorPick else {
                throw GameError("You protected \(name(state, target)) last night — choose someone else")
            }
        case .villager:
            guard target != player else { throw GameError("Pick someone other than yourself") }
        }
    }

    // MARK: - Mutation (input already validated)

    private static func apply(_ action: Action, from player: PlayerID, to state: inout State) -> [GameEffect] {
        switch action {
        case .startClock:
            return startClockIfNeeded(&state)
        case .ready:
            state.acknowledged.insert(player)
            if !isPhaseComplete(state) { return startClockIfNeeded(&state) }
        case let .pick(target):
            state.nightPicks[player] = Choice(target)
            if state.roles[player] == .seer, let target {
                state.seerResults.append(SeerResult(night: state.round, target: target,
                                                    isWerewolf: state.roles[target] == .werewolf))
            }
        case .endDiscussion:
            return advance(&state)
        case let .vote(target):
            state.votes[player] = Choice(target)
        }
        return isPhaseComplete(state) ? advance(&state) : []
    }

    /// True when every living player has done what this phase asks of them.
    static func isPhaseComplete(_ state: State) -> Bool {
        let alive = living(state)
        switch state.phase {
        case .roleReveal: return alive.allSatisfy { state.acknowledged.contains($0) }
        case .night: return alive.allSatisfy { state.nightPicks[$0] != nil }
        case .voting: return alive.allSatisfy { state.votes[$0] != nil }
        case .dawn, .discussion, .verdict, .gameOver: return false
        }
    }

    // MARK: - Time

    /// Schedules the first phase's timer (later phases schedule theirs in `enter`).
    private static func startClockIfNeeded(_ state: inout State) -> [GameEffect] {
        guard !state.clockStarted, state.winner == nil, state.phase != .gameOver else { return [] }
        state.clockStarted = true
        return [.scheduleTick(after: max(0, state.phaseRemaining))]
    }

    private static func tick(_ state: inout State, elapsed: TimeInterval) -> [GameEffect] {
        guard state.winner == nil, state.phase != .gameOver else { return [] }
        // NaN and negative ticks are no time at all; anything longer than what is left (including +∞) ends the
        // phase. Clamping keeps `phaseRemaining` finite, so the state always encodes.
        let step = elapsed.isNaN ? 0 : min(max(0, elapsed), max(0, state.phaseRemaining))
        state.phaseRemaining -= step
        if state.phaseRemaining > Timing.tolerance {
            // An early or stray tick: keep waiting for the real deadline.
            state.clockStarted = true
            return [.scheduleTick(after: state.phaseRemaining)]
        }
        return advance(&state)
    }

    // MARK: - Departures

    private static func playerLeft(_ player: PlayerID, state: inout State) -> [GameEffect] {
        guard state.roles[player] != nil, !state.departed.contains(player) else { return [] }
        state.departed.insert(player)
        if state.hostID == player {
            // Prefer a living player (they're following the discussion), else anyone still connected.
            let connected = state.seats.filter { !state.departed.contains($0) }
            if let next = connected.first(where: { state.alive.contains($0) }) ?? connected.first { state.hostID = next }
        }
        guard state.winner == nil, state.phase != .gameOver else { return [] }
        if state.alive.contains(player) {
            kill(player, cause: .left, state: &state)
            let role = state.roles[player] ?? .villager
            state.pendingAnnouncements.append("\(name(state, player)) left the village. They were \(role.withArticle).")
            if state.phase == .voting {
                // Ballots cast for the leaver are handed back so those voters can choose again (otherwise they would
                // silently turn into skips and could block the real front-runner). Ballots are published when the
                // vote closes anyway, so reopening them reveals nothing secret.
                for (voter, choice) in state.votes where choice.target == player { state.votes[voter] = nil }
            }
        }
        if let winner = winningTeam(state) { return endGame(&state, winner: winner) }
        return isPhaseComplete(state) ? advance(&state) : []
    }

    // MARK: - Phase machine

    /// Ends the current phase (timer ran out, everyone acted, or the host called the vote).
    static func advance(_ state: inout State) -> [GameEffect] {
        switch state.phase {
        case .roleReveal:
            return startNight(&state)
        case .night:
            return resolveNight(&state)
        case .dawn:
            if let winner = winningTeam(state) { return endGame(&state, winner: winner) }
            return enter(.discussion, duration: discussionLength(state), state: &state)
        case .discussion:
            state.tally = nil
            return enter(.voting, duration: Timing.voting, state: &state,
                         line: "Day \(state.round): voting is open.")
        case .voting:
            return resolveVote(&state)
        case .verdict:
            if let winner = winningTeam(state) { return endGame(&state, winner: winner) }
            return startNight(&state)
        case .gameOver:
            return []
        }
    }

    /// The full discussion while at least two living people can talk; `Timing.quietDiscussion` otherwise.
    static func discussionLength(_ state: State) -> TimeInterval {
        let people = living(state).filter { !state.computers.contains($0) }.count
        return people >= 2 ? Timing.discussion : Timing.quietDiscussion
    }

    private static func startNight(_ state: inout State) -> [GameEffect] {
        state.round += 1
        state.nightVictim = nil
        return enter(.night, duration: Timing.night, state: &state,
                     line: "Night \(state.round) falls. Everyone, make your choice.")
    }

    /// Switches phase, clears per-phase input, flushes queued departure announcements and starts the timer.
    @discardableResult
    static func enter(_ phase: Phase, duration: TimeInterval, state: inout State,
                      line: String? = nil, announce: Bool = false) -> [GameEffect] {
        state.phase = phase
        state.phaseSerial += 1
        state.phaseDuration = duration
        state.phaseRemaining = duration
        state.clockStarted = true
        state.acknowledged = []
        state.nightPicks = [:]
        state.votes = [:]
        var effects: [GameEffect] = []
        for pending in state.pendingAnnouncements {
            addLog(pending, to: &state)
            effects.append(.announce(pending))
        }
        state.pendingAnnouncements = []
        if let line {
            addLog(line, to: &state)
            if announce { effects.append(.announce(line)) }
        }
        if phase != .gameOver { effects.append(.scheduleTick(after: duration)) }
        return effects
    }

    static func addLog(_ line: String, to state: inout State) {
        state.log.append(line)
        if state.log.count > logLength { state.log.removeFirst(state.log.count - logLength) }
    }

    static func kill(_ player: PlayerID, cause: DeathCause, state: inout State) {
        guard state.alive.remove(player) != nil else { return }
        state.deaths.append(Death(player: player, role: state.roles[player] ?? .villager, cause: cause, round: state.round))
        state.nightPicks[player] = nil
        state.votes[player] = nil
    }

    @discardableResult
    static func endGame(_ state: inout State, winner: Team) -> [GameEffect] {
        state.winner = winner
        let line = winner == .village ? "The village wins. Every werewolf is gone." : werewolfWinLine(state)
        var effects = enter(.gameOver, duration: 0, state: &state, line: line)
        let winners = state.seats.filter { state.roles[$0]?.team == winner }
        effects.append(.haptic(.success, players: winners))
        return effects
    }

    /// The werewolves also win on equal numbers (1 against 1 is the usual ending), so "outnumber" is only said
    /// when it is true.
    static func werewolfWinLine(_ state: State) -> String {
        let wolves = state.alive.filter { state.roles[$0] == .werewolf }.count
        return wolves > state.alive.count - wolves ? "The werewolves win. They outnumber the village."
                                                   : "The werewolves win. The village can no longer outvote them."
    }

    // MARK: - Night

    /// The werewolves' victim: plurality of living wolves' votes for living non-wolves; ties broken by the RNG.
    static func werewolfVictim(_ state: inout State) -> PlayerID? {
        var counts: [PlayerID: Int] = [:]
        for wolf in living(state) where state.roles[wolf] == .werewolf {
            guard let target = state.nightPicks[wolf]?.target, state.alive.contains(target),
                  state.roles[target] != .werewolf else { continue }
            counts[target, default: 0] += 1
        }
        guard let top = counts.values.max() else { return nil }
        let leaders = state.seats.filter { counts[$0] == top }   // seat order keeps the tie-break deterministic
        if leaders.count == 1 { return leaders[0] }
        return state.rng.element(of: leaders)
    }

    private static func resolveNight(_ state: inout State) -> [GameEffect] {
        let victim = werewolfVictim(&state)
        let doctor = living(state).first { state.roles[$0] == .doctor }
        let protected = doctor.flatMap { state.nightPicks[$0]?.target }
        if doctor != nil { state.lastDoctorPick = protected }
        var killed: PlayerID?
        if let victim, victim != protected {
            kill(victim, cause: .killed, state: &state)
            killed = victim
        }
        state.nightVictim = killed
        let line: String
        if let killed {
            let role = state.roles[killed] ?? .villager
            line = "\(name(state, killed)) was killed in the night. They were \(role.withArticle)."
        } else {
            line = "Morning. Nobody died last night."
        }
        // Logged, not toasted: the dawn screen already shows who died in big type.
        var effects = enter(.dawn, duration: Timing.dawn, state: &state, line: line, announce: false)
        effects.insert(.haptic(.heavy, players: []), at: 0)
        return effects
    }

    // MARK: - Day

    private static func resolveVote(_ state: inout State) -> [GameEffect] {
        let alive = living(state)
        var voters: [PlayerID: [PlayerID]] = [:]
        var skipped: [PlayerID] = []
        var abstained = 0
        for voter in alive {   // seat order, so each voter list is in seat order too
            guard let choice = state.votes[voter] else { abstained += 1; continue }
            if let target = choice.target {
                // Votes for someone who has since died were handed back in `playerLeft`; never count them.
                if state.alive.contains(target) { voters[target, default: []].append(voter) } else { abstained += 1 }
            } else {
                skipped.append(voter)
            }
        }
        let skips = skipped.count
        let top = voters.values.map(\.count).max() ?? 0
        let leaders = state.seats.filter { voters[$0]?.count == top && top > 0 }
        let eliminated: PlayerID? = (leaders.count == 1 && top > skips) ? leaders[0] : nil
        // Most votes first; equal counts in seat order (explicitly — `sorted` is not documented to be stable).
        let entries = state.seats.enumerated()
            .compactMap { seat, id in voters[id].map { (seat, TallyEntry(player: id, votes: $0.count, voters: $0)) } }
            .sorted { $0.1.votes != $1.1.votes ? $0.1.votes > $1.1.votes : $0.0 < $1.0 }
            .map(\.1)
        state.tally = VoteTally(day: state.round, entries: entries, skips: skips, abstained: abstained,
                                eliminated: eliminated, skipped: skipped)
        let line: String
        if let eliminated {
            kill(eliminated, cause: .voted, state: &state)
            let role = state.roles[eliminated] ?? .villager
            line = "The village voted out \(name(state, eliminated)). They were \(role.withArticle)."
        } else if top == 0 && skips == 0 {
            line = "Nobody voted — nobody was eliminated."
        } else if skips >= top {
            line = "The village chose to skip — nobody was eliminated."
        } else {
            line = "The vote was tied — nobody was eliminated."
        }
        // Logged, not toasted: the verdict screen already says it.
        return enter(.verdict, duration: Timing.verdict, state: &state, line: line, announce: false)
    }
}
