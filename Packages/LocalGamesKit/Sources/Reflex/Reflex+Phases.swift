import Foundation
import GameCore

/// Timers and phase transitions: intro → play (→ live) → results → next round or finished.
extension Reflex {
    // MARK: - Time

    static func tick(_ state: inout State, elapsed: TimeInterval) -> [GameEffect] {
        guard state.phase != .finished else { return [] }
        state.clockStarted = true
        if elapsed.isFinite, elapsed > 0 { state.phaseElapsed += elapsed }
        let remaining = state.phaseLength - state.phaseElapsed
        // An early or stray tick only re-arms the timer for what is left.
        if remaining > timerTolerance { return [.scheduleTick(after: remaining)] }
        return advance(&state)
    }

    /// Moves to the next phase or play stage when its timer runs out.
    static func advance(_ state: inout State) -> [GameEffect] {
        switch state.phase {
        case .intro:
            return beginPlay(&state)
        case .play:
            return state.isLive ? endPlay(&state) : goLive(&state)
        case .results:
            if state.isLastRound {
                finish(&state, reason: .completed)
                return []
            }
            beginIntro(&state, round: state.roundIndex + 1)
            return [.scheduleTick(after: introSeconds)]
        case .finished:
            return []
        }
    }

    static func startTimer(_ state: inout State, _ seconds: TimeInterval) {
        state.phaseLength = seconds
        state.phaseElapsed = 0
    }

    // MARK: - Phases

    static func beginIntro(_ state: inout State, round: Int) {
        state.roundIndex = round
        state.phase = .intro
        state.isLive = false
        state.stage += 1
        state.spec = makeSpec(for: state.plan[round], rng: &state.rng)
        state.answerOrder = []
        state.answerTimes = [:]
        state.outPlayers = []
        state.taps = [:]
        state.liveSince = nil
        state.results = []
        startTimer(&state, introSeconds)
    }

    static func beginPlay(_ state: inout State) -> [GameEffect] {
        state.phase = .play
        state.isLive = false
        state.stage += 1
        switch state.spec {
        case let .greenLight(wait):
            startTimer(&state, wait)
            return [.scheduleTick(after: wait)]
        case let .simon(sequence):
            let watch = simonWatchSeconds(count: sequence.count)
            startTimer(&state, watch)
            return [.scheduleTick(after: watch)]
        case .oddOneOut, .quickMath, .colourWord, .tapFrenzy:
            return goLive(&state)
        }
    }

    static func goLive(_ state: inout State) -> [GameEffect] {
        state.isLive = true
        state.stage += 1
        state.liveSince = clock()
        let length = state.game.playSeconds + (state.game == .tapFrenzy ? frenzyGrace : 0)
        startTimer(&state, length)
        var effects: [GameEffect] = [.scheduleTick(after: length)]
        if state.game == .greenLight { effects.insert(.haptic(.heavy, players: []), at: 0) }
        return effects
    }

    static func endPlay(_ state: inout State) -> [GameEffect] {
        let lines = roundResults(state)
        for line in lines {
            state.scores[line.player, default: 0] += line.points
            if line.place == 1 { state.roundWins[line.player, default: 0] += 1 }
        }
        state.results = lines
        state.phase = .results
        state.isLive = false
        state.stage += 1
        let length = state.isLastRound ? finalResultsSeconds : resultsSeconds
        startTimer(&state, length)
        var effects: [GameEffect] = []
        let frenzyWinners = lines.filter { $0.place == 1 }.map(\.player)
        if state.game == .tapFrenzy, !frenzyWinners.isEmpty { effects.append(.haptic(.success, players: frenzyWinners)) }
        effects.append(.scheduleTick(after: length))
        return effects
    }

    static func finish(_ state: inout State, reason: EndReason) {
        state.phase = .finished
        state.isLive = false
        state.stage += 1
        state.endReason = reason
        startTimer(&state, 0)
    }

    /// Placings and points for the round that just ended, placed players first.
    static func roundResults(_ state: State) -> [ResultLine] {
        var placed: [ResultLine] = []
        var unplaced: [ResultLine] = []
        if state.game == .tapFrenzy {
            let counts = state.active.map { state.taps[$0] ?? 0 }
            for (player, n) in zip(state.active, counts) {
                if n > 0 {
                    let place = 1 + counts.filter { $0 > n }.count     // ties share a place
                    placed.append(ResultLine(player: player, place: place, points: points(forPlace: place),
                                             detail: "\(n) tap\(n == 1 ? "" : "s")", taps: n))
                } else {
                    unplaced.append(ResultLine(player: player, place: nil, points: 0, detail: "No taps"))
                }
            }
            placed = placed.enumerated().sorted { a, b in
                a.element.place == b.element.place ? a.offset < b.offset : (a.element.place ?? 0) < (b.element.place ?? 0)
            }.map(\.element)
        } else {
            let order = state.answerOrder.filter { state.active.contains($0) }
            for (i, player) in order.enumerated() {
                let time = state.answerTimes[player]
                placed.append(ResultLine(player: player, place: i + 1, points: points(forPlace: i + 1),
                                         detail: time.map(timeText) ?? "Correct", time: time))
            }
            for player in state.active where !order.contains(player) {
                let detail = state.outPlayers.contains(player) ? outText(state.game) : "Too slow"
                unplaced.append(ResultLine(player: player, place: nil, points: 0, detail: detail))
            }
        }
        return placed + unplaced
    }

    public static func points(forPlace place: Int) -> Int {
        pointsByPlace.indices.contains(place - 1) ? pointsByPlace[place - 1] : 0
    }

    /// "0.42 s".
    public static func timeText(_ seconds: TimeInterval) -> String {
        let hundredths = Int((max(0, min(seconds, 9_999)) * 100).rounded())
        let fraction = hundredths % 100
        return "\(hundredths / 100).\(fraction < 10 ? "0" : "")\(fraction) s"
    }

    static func outText(_ game: MicroGame) -> String {
        switch game {
        case .greenLight: return "Too early"
        case .simon: return "Wrong order"
        case .oddOneOut: return "Wrong picture"
        case .quickMath, .colourWord, .tapFrenzy: return "Wrong answer"
        }
    }
}
