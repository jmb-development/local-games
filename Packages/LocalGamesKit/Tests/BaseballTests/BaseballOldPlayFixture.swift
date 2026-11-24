import GameCore
@testable import Baseball

/// One fielded play from a fixed setup (bases, outs and the swing drawn from the seed): the first fielder taps
/// right on time, then nobody touches anything until the host has settled it. Returns a line describing how it settled
/// ("seed bases outs kind runners runs outsAfter runsAfter"), or nil when the swing makes no fielding chance. `sawThrowChoice` is called when the catch opened a
/// throw choice (which then times out to the usual throw). The tap comes from the player running the fielder
/// (`FieldChance.by`) when there is one, and nobody steers: `sawRoute` is called with the settled play's route,
/// which must stay empty (the fielder auto-runs exactly as before). `chase`: steering on in the match (off is
/// what an App Store build plays while the gate is off). `roles`: defense roles on in the match
/// (`Baseball.defenseRoles`). `flight`: real batted-ball flight, off (the rules table these plays were recorded
/// on, and what an App Store build plays while that gate is off). `running`: base running, off by default: these
/// are the old play's ends, and with base running on every play is live and settles its own way
/// (`BaseballRunningTests`).
enum OldPlays {
    static func run(seed: UInt64, chase: Bool = Baseball.chaseFielding, roles: Bool = false, flight: Bool = false,
                    running: Bool = false,
                    sawThrowChoice: () -> Void = {},
                    sawRoute: ([Baseball.ChaseMark]?, PlayerID?) -> Void = { _, _ in }) throws -> String? {
        var rng = GameRNG(seed: seed &* 7919 &+ 3)
        var sim = Table(playerCount: 4, seed: seed)
        sim.overrideState(Baseball.initialState(players: sim.players, seed: seed, chase: chase, roles: roles,
                                                running: running, flight: flight))
        if running { sim.state.bots = Set(sim.state.teams[sim.state.half]) }
        let bases = Int.random(in: 1...7, using: &rng)
        let outs = Int.random(in: 0...2, using: &rng)
        sim.state.bases = bases
        sim.state.outs = outs
        let y = Double.random(in: -0.8...0.8, using: &rng)
        let late = Double.random(in: -0.1...0.1, using: &rng)
        let over = Double.random(in: -0.35...0.35, using: &rng)
        let power = Double.random(in: 0.2...1, using: &rng)
        guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { return nil }
        try sim.send(.pitch(Baseball.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: pitcher)
        guard let p = sim.state.pitch else { return nil }
        while Baseball.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 { try sim.tick(Baseball.dt) }
        try sim.send(.swing(Baseball.Swing(pitch: p.number, time: p.plateTime + late, height: p.y + over, power: power)),
                     as: batter)
        guard let chance = sim.state.chance else { return nil }
        while Baseball.phaseElapsed(sim.state) < chance.time { try sim.tick(Baseball.dt) }
        let fielder = chance.by ?? sim.state.teams[1 - sim.state.half][0]
        try sim.send(.field(Baseball.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder)
        if sim.state.throwChoice != nil { sawThrowChoice() }
        var steps = 0
        while sim.state.hit == nil, steps < 600 { try sim.tick(Baseball.dt); steps += 1 }
        guard let hit = sim.state.hit else { return "\(seed) stalled" }
        sawRoute(hit.route, chance.by)
        let runners = hit.runners.map(String.init).joined(separator: ",")
        return "\(seed) \(bases) \(outs) \(hit.kind.rawValue) \(runners) \(hit.runs) \(sim.state.outs) \(sim.state.runs[sim.state.half])"
    }
}
