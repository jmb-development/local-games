import Foundation
import GameCore
import RealtimeKit

/// Everything around the races themselves: the setup vote before the first race, starting a race on a circuit,
/// cup points after each race, the standings between races, and the cup's final result.
///
/// Setup: every person taps a cup, a circuit or "Random" (computer players don't vote and are never waited for).
/// The choice is made as soon as everyone has voted, or when the timer runs out (30 s, cut to 12 s once anyone has
/// voted). Cup votes against single-race votes decide the mode (a tie is a coin flip); within it, the most-voted
/// choice wins (a tie is drawn at random). Nobody voting means a single race on `State.randomTrack`.
///
/// Cup: four races; after each one every driver gets points for their place (`RaceCups.points`, nothing for leaving
/// before the line), then the standings show for 12 s or until everyone taps "Next race". The cup leader starts at
/// the back of the next grid. After the last race the match is over and the result ranks the cup points (ties go
/// to the better place in the last race); a time trial cup (one driver) is about the total time.
extension Racing {
    // MARK: Actions

    static func choose(_ s: inout State, _ choice: RaceChoice, by player: PlayerID) throws -> [GameEffect] {
        switch s.phase {
        case .setup: break
        case .finished: throw GameError.gameOver
        default: throw GameError("The race has already been picked")
        }
        guard let i = s.racers.firstIndex(where: { $0.id == player && !$0.hasLeft }) else {
            throw GameError("You're not in this race")
        }
        guard choice.isValid else { throw GameError("That race isn't on the menu") }
        let firstVote = !s.racers.contains { !$0.hasLeft && $0.vote != nil }
        s.racers[i].vote = choice
        if firstVote { s.waitSteps = min(s.waitSteps, setupAfterVoteSteps) }
        if everyoneVoted(s) { return resolveSetup(&s) }
        return []
    }

    /// A driver builds their kart. Before a race only (the vote, the countdown, the cup standings), so nobody's
    /// kart changes under them mid-race.
    static func chooseBuild(_ s: inout State, _ code: Int, by player: PlayerID) throws -> [GameEffect] {
        switch s.phase {
        case .setup, .countdown, .standings: break
        case .finished: throw GameError.gameOver
        case .racing: throw GameError("Kart parts can only be swapped between races")
        }
        guard let i = s.racers.firstIndex(where: { $0.id == player && !$0.hasLeft }) else {
            throw GameError("You're not in this race")
        }
        guard let build = KartBuild(code: code) else { throw GameError("That part isn't in the cupboard") }
        s.racers[i].build = build
        s.racers[i].kart.build = build
        return []
    }

    static func markReady(_ s: inout State, _ player: PlayerID) throws -> [GameEffect] {
        switch s.phase {
        case .standings: break
        case .finished: throw GameError.gameOver
        default: throw GameError("The next race is already on its way")
        }
        guard let i = s.racers.firstIndex(where: { $0.id == player && !$0.hasLeft }) else {
            throw GameError("You're not in this cup")
        }
        s.racers[i].ready = true
        if everyoneReady(s) { return nextRace(&s) }
        return []
    }

    // MARK: Timers

    static func tickSetup(_ s: inout State, steps: Int) -> [GameEffect] {
        s.waitSteps -= steps
        return s.waitSteps <= 0 ? resolveSetup(&s) : []
    }

    static func tickStandings(_ s: inout State, steps: Int) -> [GameEffect] {
        s.waitSteps -= steps
        return s.waitSteps <= 0 || everyoneReady(s) ? nextRace(&s) : []
    }

    // MARK: Leaving

    /// Someone left while the race was being picked: the rest carry on (one left on their own gets a time trial),
    /// and their missing vote no longer holds anyone up.
    static func leftDuringSetup(_ s: inout State, _ player: PlayerID) -> [GameEffect] {
        var effects: [GameEffect] = [.announce("\(name(player, in: s)) left")]
        let present = s.racers.filter { !$0.hasLeft }
        guard !present.isEmpty else {
            s.phase = .finished
            s.endedByDepartures = true
            return effects
        }
        s.startedWith = present.count
        s.itemsOn = present.count > 1
        if everyoneVoted(s) { effects += resolveSetup(&s) }
        return effects
    }

    /// Someone left between two cup races: the cup goes on while two drivers are left (or one in a time trial).
    static func leftDuringStandings(_ s: inout State, _ player: PlayerID) -> [GameEffect] {
        var effects: [GameEffect] = [.announce("\(name(player, in: s)) left the cup")]
        let present = s.racers.filter { !$0.hasLeft }
        if present.isEmpty || (s.startedWith > 1 && present.count < 2) {
            s.phase = .finished
            s.endedByDepartures = true
            if let survivor = present.first { effects.append(.haptic(.success, players: [survivor.id])) }
        } else if everyoneReady(s) {
            effects += nextRace(&s)
        }
        return effects
    }

    // MARK: Picking

    /// Every person still here has voted (true when only computer players are left).
    static func everyoneVoted(_ s: State) -> Bool {
        s.racers.allSatisfy { $0.hasLeft || $0.isBot || $0.vote != nil }
    }

    /// Every person still here has tapped "Next race".
    static func everyoneReady(_ s: State) -> Bool {
        s.racers.allSatisfy { $0.hasLeft || $0.isBot || $0.ready }
    }

    /// The winning choice. Draws from `rng` only to break a tie, so a unanimous vote leaves it untouched.
    static func winningChoice(_ votes: [RaceChoice], rng: inout GameRNG) -> RaceChoice {
        guard !votes.isEmpty else { return .random }
        let cups = votes.filter(\.isCup), singles = votes.filter { !$0.isCup }
        let pool: [RaceChoice]
        if cups.count != singles.count {
            pool = cups.count > singles.count ? cups : singles
        } else {
            pool = rng.int(in: 0...1) == 0 ? cups : singles
        }
        var counts: [RaceChoice: Int] = [:]
        for choice in pool { counts[choice, default: 0] += 1 }
        let best = counts.values.max() ?? 0
        let top = counts.filter { $0.value == best }.map(\.key).sorted { $0.sortKey < $1.sortKey }
        guard top.count > 1 else { return top.first ?? .random }
        return top[rng.int(in: 0...(top.count - 1))]
    }

    /// Ends the setup phase with the winning choice and starts the first race.
    static func resolveSetup(_ s: inout State) -> [GameEffect] {
        let votes = s.racers.filter { !$0.hasLeft }.compactMap(\.vote)
        let choice = winningChoice(votes, rng: &s.rng)
        for i in s.racers.indices { s.racers[i].vote = nil }
        s.race = 0
        switch choice {
        case .random:
            s.mode = .single
            startRace(&s, on: s.randomTrack)
        case let .track(id):
            s.mode = .single
            startRace(&s, on: id)
        case let .cup(id):
            guard let cup = RaceCups.cup(id), let first = cup.tracks.first else {
                s.mode = .single
                startRace(&s, on: s.randomTrack)
                break
            }
            s.mode = .cup(id)
            startRace(&s, on: first)
        }
        return [.haptic(.medium, players: [])]
    }

    // MARK: Races

    /// Puts every kart on the grid of circuit `id` and starts the countdown. The first race lines up in seat
    /// order; later cup races put the cup leader at the back (fewest points on pole).
    static func startRace(_ s: inout State, on id: RaceTrackID) {
        let circuit = RaceCircuit.local(id)
        s.circuit = circuit
        let track = RaceCourse.course(for: circuit).track
        s.laps = Racing.laps(lapLength: track.length)
        RaceSceneRules.pickEventLaps(&s, scene: RaceCourse.course(for: circuit).scene?.scene)
        var grid = s.racers.indices.filter { !s.racers[$0].hasLeft }
        if s.race > 0 {
            grid.sort { a, b in
                let ra = s.racers[a], rb = s.racers[b]
                return ra.points != rb.points ? ra.points < rb.points : ra.seat < rb.seat
            }
        }
        grid += s.racers.indices.filter { s.racers[$0].hasLeft }
        for (slot, i) in grid.enumerated() {
            let pose = RaceGrid.pose(slot: slot, track: track)
            let proj = track.closestPoint(to: pose.position)
            var r = s.racers[i]
            r.car = CarState(position: pose.position, heading: pose.heading, speed: 0)
            r.input = .none
            r.driftHeld = false
            r.segment = proj.segmentIndex
            r.progress = track.progress(atDistance: proj.distanceAlong)
            r.lap = 0
            r.nextCheckpoint = 1
            r.lapStart = 0
            r.bestLap = nil
            r.finishTime = nil
            r.offTrack = false
            r.kart = KartState(build: r.build)
            r.item = nil
            r.shield = 0
            r.wantsItem = false
            r.bumpCooldown = 0
            r.hazardCooldown = 0
            r.ready = false
            r.vote = nil
            s.racers[i] = r
        }
        s.phase = .countdown
        s.countdownSteps = countdownSteps
        s.raceSteps = 0
        s.closingAt = nil
        s.finishers = 0
        s.endedByDepartures = false
        s.itemsOn = s.startedWith > 1
        s.boxes = Array(repeating: 0, count: s.itemsOn ? circuit.boxes.count : 0)
        s.shots = []
        s.traps = []
        s.hits = []
        s.waitSteps = 0
    }

    /// A race just finished (`phase == .finished`). In a cup: hand out the points, then show the standings, or
    /// end the match after the last race (or when too few drivers are left). A single race just ends.
    static func raceEnded(_ s: inout State) -> [GameEffect] {
        guard let id = s.mode?.cupID, let cup = RaceCups.cup(id) else { return [] }
        let raceTime = Double(s.raceSteps) * dt
        for (index, r) in finalOrder(s).enumerated() {
            guard let i = s.racers.firstIndex(where: { $0.id == r.id }) else { continue }
            let tookPart = !r.hasLeft || r.finishTime != nil
            let earned = tookPart ? RaceCups.points(forPlace: index + 1) : 0
            s.racers[i].gained = earned
            s.racers[i].points += earned
            s.racers[i].lastPlace = tookPart ? index + 1 : 0
            if tookPart { s.racers[i].cupTime += r.finishTime ?? raceTime }
        }
        guard s.race + 1 < cup.tracks.count, !s.endedByDepartures else {
            s.phase = .finished
            return []
        }
        s.phase = .standings
        s.waitSteps = standingsSteps
        for i in s.racers.indices { s.racers[i].ready = false }
        return []
    }

    /// The next race of the cup (or the end of the match after the last one).
    static func nextRace(_ s: inout State) -> [GameEffect] {
        guard let id = s.mode?.cupID, let cup = RaceCups.cup(id), s.race + 1 < cup.tracks.count else {
            s.phase = .finished
            return []
        }
        s.race += 1
        startRace(&s, on: cup.tracks[s.race])
        return []
    }

    // MARK: Views and result

    static func cupView(_ s: State) -> CupView? {
        guard let id = s.mode?.cupID else { return nil }
        var view = CupView(id: id, race: s.race)
        if s.phase == .standings || s.phase == .finished {
            let solo = s.startedWith == 1
            view.scores = s.racers.map { r in
                CupScore(id: r.id, points: r.points, gained: r.gained > 0 ? r.gained : nil,
                         place: r.lastPlace > 0 ? r.lastPlace : nil, time: solo ? round2(r.cupTime) : nil,
                         ready: r.ready, left: r.hasLeft)
            }
        }
        return view
    }

    /// Cup order: drivers still here by points (a time trial cup by total time), ties to the better place in the
    /// last race, then seat; then everyone who left, by points.
    static func cupOrder(_ s: State) -> [Racer] {
        let solo = s.startedWith == 1
        func ahead(_ a: Racer, _ b: Racer) -> Bool {
            if solo && a.cupTime != b.cupTime { return a.cupTime < b.cupTime }
            if a.points != b.points { return a.points > b.points }
            let pa = a.lastPlace > 0 ? a.lastPlace : Int.max, pb = b.lastPlace > 0 ? b.lastPlace : Int.max
            return pa != pb ? pa < pb : a.seat < b.seat
        }
        return s.racers.filter { !$0.hasLeft }.sorted(by: ahead) + s.racers.filter(\.hasLeft).sorted(by: ahead)
    }

    static func cupResult(_ s: State, cup id: Int) -> GameResult {
        let order = cupOrder(s)
        let cupName = RaceCups.cup(id)?.name ?? "Cup"
        let solo = s.startedWith == 1
        var standings: [PlayerStanding] = []
        var rank = 0
        var leaversRank: Int?
        for (index, r) in order.enumerated() {
            if r.hasLeft {
                // Everyone who left shares the last rank.
                let shared = leaversRank ?? index + 1
                leaversRank = shared
                standings.append(PlayerStanding(playerID: r.id, rank: shared, detail: "Left the cup"))
            } else {
                rank = index + 1
                let detail = solo ? "Total \(RaceFormat.time(r.cupTime))" : RaceFormat.points(r.points)
                standings.append(PlayerStanding(playerID: r.id, rank: rank, detail: detail))
            }
        }
        let headline: String
        if let first = order.first, !first.hasLeft {
            let winner = name(first.id, in: s)
            if solo {
                headline = s.endedByDepartures ? "Cup abandoned" : "\(cupName): \(RaceFormat.time(first.cupTime))"
            } else if s.endedByDepartures {
                headline = "\(winner) wins the \(cupName) — everyone else left"
            } else {
                headline = "\(winner) wins the \(cupName)"
            }
        } else {
            headline = "Cup abandoned"
        }
        return GameResult(standings: standings, headline: headline)
    }
}
