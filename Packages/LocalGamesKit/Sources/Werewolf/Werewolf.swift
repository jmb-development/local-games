import Foundation
import GameCore

/// Werewolf: a social-deduction party game where the app is the narrator. Nobody sits out as moderator and
/// nobody closes their eyes — at night every living player makes a choice on their own phone (villagers get a
/// dummy prompt), so phone activity gives nothing away.
///
/// Flow: `.roleReveal` → `.night` → `.dawn` → `.discussion` → `.voting` → `.verdict` → (win check) → `.night` …
/// Every phase has a timer driven by `.scheduleTick`; `phaseRemaining` makes stale or early ticks harmless.
public enum Werewolf: GameDefinition {
    // MARK: - Model

    public enum Team: String, Codable, Sendable, Hashable, CaseIterable {
        case village, werewolves

        /// "The village" / "The werewolves".
        public var name: String { self == .village ? "The village" : "The werewolves" }
    }

    public enum Role: String, Codable, Sendable, Hashable, CaseIterable {
        case werewolf, seer, doctor, villager

        public var name: String {
            switch self {
            case .werewolf: return "Werewolf"
            case .seer: return "Seer"
            case .doctor: return "Doctor"
            case .villager: return "Villager"
            }
        }

        /// "a Werewolf", "the Seer" — for announcements.
        public var withArticle: String {
            switch self {
            case .werewolf, .villager: return "a \(name)"
            case .seer, .doctor: return "the \(name)"
            }
        }

        public var team: Team { self == .werewolf ? .werewolves : .village }
    }

    public enum Phase: String, Codable, Sendable, Hashable, CaseIterable {
        case roleReveal, night, dawn, discussion, voting, verdict, gameOver
    }

    public enum DeathCause: String, Codable, Sendable, Hashable {
        /// Killed by the werewolves at night.
        case killed
        /// Voted out by the village.
        case voted
        /// Left the game (disconnected).
        case left
    }

    /// A dead player; their role is public.
    public struct Death: Codable, Sendable, Hashable {
        public var player: PlayerID
        public var role: Role
        public var cause: DeathCause
        /// Night/day number when they died (0 = during the role reveal).
        public var round: Int
    }

    /// A submitted night pick or day vote. `target == nil` means "nobody" / skip.
    public struct Choice: Codable, Sendable, Hashable {
        public var target: PlayerID?
        public init(_ target: PlayerID?) { self.target = target }
    }

    public struct SeerResult: Codable, Sendable, Hashable {
        public var night: Int
        public var target: PlayerID
        public var isWerewolf: Bool
    }

    /// One werewolf's vote tonight (visible to the other werewolves only).
    public struct WolfVote: Codable, Sendable, Hashable {
        public var wolf: PlayerID
        public var target: PlayerID?
    }

    public struct TallyEntry: Codable, Sendable, Hashable {
        public var player: PlayerID
        public var votes: Int
        /// Who voted for `player`, in seat order. Ballots are open once voting closes, like a show of hands.
        public var voters: [PlayerID]

        public init(player: PlayerID, votes: Int, voters: [PlayerID] = []) {
            self.player = player
            self.votes = votes
            self.voters = voters
        }
    }

    /// The result of a day's vote, published when voting closes. Like hands raised around a real table, it says
    /// who voted for whom (who voted how is fair game for the next discussion); nothing about roles.
    public struct VoteTally: Codable, Sendable, Hashable {
        public var day: Int
        /// Players who received votes, most votes first.
        public var entries: [TallyEntry]
        public var skips: Int
        /// Living players who never voted.
        public var abstained: Int
        /// Who was voted out, if anyone.
        public var eliminated: PlayerID?
        /// Who chose to skip, in seat order.
        public var skipped: [PlayerID]

        public init(day: Int, entries: [TallyEntry], skips: Int, abstained: Int, eliminated: PlayerID?,
                    skipped: [PlayerID] = []) {
            self.day = day
            self.entries = entries
            self.skips = skips
            self.abstained = abstained
            self.eliminated = eliminated
            self.skipped = skipped
        }
    }

    /// Phase lengths in seconds.
    public enum Timing {
        public static let roleReveal: TimeInterval = 60
        public static let night: TimeInterval = 45
        public static let dawn: TimeInterval = 5
        public static let discussion: TimeInterval = 120
        /// The discussion when at most one living player is a person (the rest are computer players, who can't
        /// talk): long enough to study the vote record, short enough not to sit and wait.
        public static let quietDiscussion: TimeInterval = 15
        public static let voting: TimeInterval = 45
        public static let verdict: TimeInterval = 6
        /// A tick this close to the deadline counts as on time.
        static let tolerance: TimeInterval = 0.25
    }

    /// Lines kept in the public announcements log.
    public static let logLength = 8

    public struct State: Codable, Sendable {
        /// Seat order (lobby order; the host is first).
        public var seats: [PlayerID]
        /// Display names, so text never shows raw IDs.
        public var names: [PlayerID: String]
        public var roles: [PlayerID: Role]
        /// Living players.
        public var alive: Set<PlayerID>
        /// Players who disconnected (they are also dead).
        public var departed: Set<PlayerID> = []
        public var deaths: [Death] = []
        public var phase: Phase = .roleReveal
        /// Night/day number (0 during the role reveal).
        public var round: Int = 0
        /// Increments on every phase change, so clients restart their local countdown.
        public var phaseSerial: Int = 0
        public var phaseDuration: TimeInterval = Timing.roleReveal
        /// Seconds left in this phase, reduced by every `.tick`.
        public var phaseRemaining: TimeInterval = Timing.roleReveal
        /// Players who tapped "Got it" during the role reveal.
        public var acknowledged: Set<PlayerID> = []
        /// Tonight's picks by living players.
        public var nightPicks: [PlayerID: Choice] = [:]
        /// Today's votes by living players.
        public var votes: [PlayerID: Choice] = [:]
        public var seerResults: [SeerResult] = []
        /// Whom the Doctor protected last night (nil = nobody), for the no-repeat rule.
        public var lastDoctorPick: PlayerID?
        /// The werewolves' victim last night (shown at dawn); nil if nobody died.
        public var nightVictim: PlayerID?
        public var tally: VoteTally?
        /// The last `logLength` announcements.
        public var log: [String] = []
        /// Departures not yet announced (announced at the next phase change).
        public var pendingAnnouncements: [String] = []
        public var hostID: PlayerID
        public var winner: Team?
        public var rng: GameRNG
        /// True once the first phase timer has been scheduled. `initialState` cannot return effects, so the
        /// role-reveal timer is started by the first `.startClock` (sent automatically by every client) or "Got it".
        public var clockStarted = false
        /// Computer players (`PlayerInfo.isBot`). They can't discuss, which shortens the day when they are nearly
        /// the only ones left alive.
        public var computers: Set<PlayerID> = []
    }

    public enum Action: Codable, Sendable, Hashable {
        /// "Got it" after seeing your role.
        case ready
        /// Night choice: victim (werewolves), check (Seer), protect (Doctor), suspect (Villager). nil = nobody.
        case pick(PlayerID?)
        /// Host only: end the discussion early and open the vote.
        case endDiscussion
        /// Day vote; nil = skip.
        case vote(PlayerID?)
        /// Sent automatically by each client when the match starts, so the host schedules the role-reveal timer.
        /// Idempotent, and never rejected for a player in the game (only strangers get `GameError.unknownPlayer`).
        case startClock
    }

    /// Client-only bookkeeping for `autoActions`.
    public struct LocalState: Sendable, Hashable {
        /// True once this client has asked the host to start the role-reveal timer.
        public var askedForClock = false
        public init() {}
    }

    public struct PublicView: Codable, Sendable, Equatable {
        public var phase: Phase
        /// Night/day number.
        public var round: Int
        /// Changes whenever the phase changes; clients restart their countdown from receipt.
        public var phaseSerial: Int
        /// Length of the current phase in seconds (0 when untimed).
        public var phaseDuration: Double
        /// Living players in seat order.
        public var living: [PlayerID]
        /// Dead players with their (revealed) roles, in order of death.
        public var dead: [Death]
        /// How many "Got it"s / picks / votes are still outstanding (count only).
        public var pending: Int
        /// How many are expected in total this phase.
        public var expected: Int
        /// Last night's victim (meaningful at dawn and during the day).
        public var nightVictim: PlayerID?
        /// The day's vote tally once voting ends.
        public var tally: VoteTally?
        /// The last few announcements, oldest first.
        public var announcements: [String]
        public var hostID: PlayerID
        public var winner: Team?
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        public var role: Role?
        public var team: Team?
        /// The other werewolves (werewolves only).
        public var fellowWolves: [PlayerID]
        /// Tonight's werewolf votes (werewolves only, during the night).
        public var packVotes: [WolfVote]
        /// Everything the Seer has learned (Seer only).
        public var seerResults: [SeerResult]
        /// True once I have tapped "Got it" / picked / voted in this phase.
        public var hasActed: Bool
        /// What I picked or voted this phase (nil = nobody/skip, or not yet).
        public var myChoice: PlayerID?
        /// Who I may pick or vote for right now.
        public var allowedTargets: [PlayerID]
        /// Whom I protected last night (Doctor only).
        public var lastDoctorPick: PlayerID?
        public var isDead: Bool
    }

    // MARK: - Info

    public static let info = GameInfo(
        id: "werewolf",
        title: "Werewolf",
        tagline: "Find the werewolves before they find you.",
        rules: """
        Werewolves are hiding among the villagers. The app is the narrator, so nobody has to sit out and nobody has to close their eyes — everyone just looks at their own screen. Keep your role secret!

        Roles: with 4–5 players there is 1 Werewolf and with 6–8 there are 2. There is always a Seer, a Doctor joins from 5 players, and everyone else is a Villager. Tap your card to see your role, then tap Got it.

        Night: every living player makes a choice on their screen, so nobody can tell who is who by watching. The Werewolves choose a victim together — they can see each other and each other's votes. The most-voted player is attacked; ties are settled by chance. The Seer checks one player and learns whether they are a werewolf. The Doctor protects one player (themselves too), but never the same person two nights in a row. Villagers answer "Who do you suspect?" just to blend in. Night ends when everyone has chosen, or after 45 seconds.

        Dawn: the app announces who was killed and reveals their role. If the Doctor protected the victim, nobody dies.

        Day: talk it over for up to 2 minutes — accuse, defend, bluff. The host can call the vote early. Then every living player votes for someone to eliminate, or skips. The player with the most votes is out and their role is revealed. A tie, or at least as many skips as votes for the leader, means nobody is eliminated. Voting ends when everyone has voted, or after 45 seconds. Then everyone sees who voted for whom — remember it tomorrow!

        Winning: the village wins when every werewolf is gone. The werewolves win as soon as they equal or outnumber everyone else still alive. Everyone on the winning team wins — even if they died along the way.

        Dead players keep watching and can see the roles of the dead, but they can't choose or vote — and no hints for the living! Anyone who leaves the game dies on the spot; if they leave mid-vote, everyone who voted for them votes again.
        """,
        symbol: "moon.stars.fill",
        categories: [.socialDeduction, .party],
        minPlayers: 4, maxPlayers: 8, minimumAge: 8, estimatedMinutes: 20)   // MultipeerConnectivity caps a session at 8 phones; role tables for 9–10 stay for a future transport

    // MARK: - Setup

    /// The roles in play for `count` players (before shuffling).
    public static func roles(forPlayerCount count: Int) -> [Role] {
        let wolves = count >= 9 ? 3 : (count >= 6 ? 2 : 1)
        var roles = Array(repeating: Role.werewolf, count: wolves)
        roles.append(.seer)
        if count >= 5 { roles.append(.doctor) }
        while roles.count < count { roles.append(.villager) }
        return Array(roles.prefix(max(0, count)))
    }

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        let seats = players.map(\.id)
        let dealt = rng.shuffled(roles(forPlayerCount: seats.count))
        var roles: [PlayerID: Role] = [:]
        for (seat, role) in zip(seats, dealt) { roles[seat] = role }
        var names: [PlayerID: String] = [:]
        for p in players where names[p.id] == nil { names[p.id] = p.name }
        var state = State(seats: seats, names: names, roles: roles, alive: Set(seats),
                          hostID: seats.first ?? PlayerID("host"), rng: rng)
        state.log = ["Welcome to the village. Peek at your role in secret."]
        state.computers = Set(players.filter(\.isBot).map(\.id))
        if let winner = winningTeam(state) { _ = endGame(&state, winner: winner) }
        return state
    }

    // MARK: - Client automation

    public static func makeLocalState(me: PlayerID, players: [PlayerInfo]) -> LocalState { LocalState() }

    /// Asks the host (once) to start the role-reveal timer: `initialState` cannot schedule a tick itself.
    public static func autoActions(local: inout LocalState, me: PlayerID,
                                   publicView: PublicView, privateView: PrivateView) -> [Action] {
        guard !local.askedForClock, publicView.phase == .roleReveal, privateView.role != nil else { return [] }
        local.askedForClock = true
        return [.startClock]
    }

    // MARK: - Views

    public static func publicView(_ state: State) -> PublicView {
        let progress = phaseProgress(state)
        return PublicView(phase: state.phase, round: state.round, phaseSerial: state.phaseSerial,
                          phaseDuration: state.phase == .gameOver ? 0 : state.phaseDuration,
                          living: living(state), dead: state.deaths,
                          pending: progress.pending, expected: progress.expected,
                          nightVictim: state.nightVictim, tally: state.tally,
                          announcements: state.log, hostID: state.hostID, winner: state.winner)
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard let role = state.roles[player] else {
            return PrivateView(role: nil, team: nil, fellowWolves: [], packVotes: [], seerResults: [],
                               hasActed: false, myChoice: nil, allowedTargets: [], lastDoctorPick: nil, isDead: true)
        }
        let isWolf = role == .werewolf
        let fellows = isWolf ? state.seats.filter { $0 != player && state.roles[$0] == .werewolf } : []
        var pack: [WolfVote] = []
        if isWolf && state.phase == .night {
            pack = state.seats.compactMap { wolf in
                guard state.roles[wolf] == .werewolf, state.alive.contains(wolf), let c = state.nightPicks[wolf] else { return nil }
                return WolfVote(wolf: wolf, target: c.target)
            }
        }
        let mine: Choice?
        switch state.phase {
        case .roleReveal: mine = state.acknowledged.contains(player) ? Choice(nil) : nil
        case .night: mine = state.nightPicks[player]
        case .voting: mine = state.votes[player]
        default: mine = nil
        }
        return PrivateView(role: role, team: role.team, fellowWolves: fellows, packVotes: pack,
                           seerResults: role == .seer ? state.seerResults : [],
                           hasActed: mine != nil, myChoice: mine?.target,
                           allowedTargets: allowedTargets(state, for: player),
                           lastDoctorPick: role == .doctor ? state.lastDoctorPick : nil,
                           isDead: !state.alive.contains(player))
    }

    public static func result(_ state: State) -> GameResult? {
        guard let winner = state.winner else { return nil }
        let standings = state.seats.map { id -> PlayerStanding in
            let role = state.roles[id] ?? .villager
            return PlayerStanding(playerID: id, rank: role.team == winner ? 1 : 2, detail: role.name)
        }
        return GameResult(standings: standings, headline: headline(for: winner))
    }

    static func headline(for winner: Team) -> String {
        winner.victoryLine
    }

    // MARK: - Queries

    /// Living players in seat order.
    static func living(_ state: State) -> [PlayerID] { state.seats.filter { state.alive.contains($0) } }

    static func name(_ state: State, _ id: PlayerID) -> String { state.names[id] ?? "A player" }

    /// Outstanding and expected acknowledgements / picks / votes in the current phase.
    static func phaseProgress(_ state: State) -> (pending: Int, expected: Int) {
        let alive = living(state)
        switch state.phase {
        case .roleReveal: return (alive.filter { !state.acknowledged.contains($0) }.count, alive.count)
        case .night: return (alive.filter { state.nightPicks[$0] == nil }.count, alive.count)
        case .voting: return (alive.filter { state.votes[$0] == nil }.count, alive.count)
        case .dawn, .discussion, .verdict, .gameOver: return (0, 0)
        }
    }

    /// Who `player` may choose right now (empty when they can't act).
    static func allowedTargets(_ state: State, for player: PlayerID) -> [PlayerID] {
        guard state.winner == nil, state.alive.contains(player), let role = state.roles[player] else { return [] }
        let alive = living(state)
        switch state.phase {
        case .night:
            if state.nightPicks[player] != nil && role != .werewolf { return [] }
            switch role {
            case .werewolf: return alive.filter { state.roles[$0] != .werewolf }
            case .doctor: return alive.filter { $0 != state.lastDoctorPick }
            case .seer, .villager: return alive.filter { $0 != player }
            }
        case .voting:
            if state.votes[player] != nil { return [] }
            return alive.filter { $0 != player }
        case .roleReveal, .dawn, .discussion, .verdict, .gameOver:
            return []
        }
    }

    /// The team that has won, if any: no werewolves alive → village; werewolves ≥ everyone else → werewolves.
    ///
    /// This also covers players leaving: leavers die, so with two or fewer living players a team has always
    /// won, and the only game that continues with fewer than `info.minPlayers` alive is the classic final
    /// three (one werewolf against two villagers), which is still a real decision for the village.
    static func winningTeam(_ state: State) -> Team? {
        let alive = living(state)
        let wolves = alive.filter { state.roles[$0] == .werewolf }.count
        if wolves == 0 { return .village }
        if wolves >= alive.count - wolves { return .werewolves }
        return nil
    }
}
