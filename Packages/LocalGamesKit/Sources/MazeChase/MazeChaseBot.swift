import Foundation
import GameCore

/// A computer pilot for Maze Chase. Maze Chase is a one-player game, so this is not a vs-computer opponent
/// (`MazeChase` is not `BotPlayable`): it is a `GameBot` that steers the chomper the way a person would, for a
/// "watch the computer play" demo, for attract screens, and as a yardstick in tests.
///
/// It reads only the public view and sends the same `.turn(_:at:swipe:)` swipes a phone sends. Every re-plan it
/// runs a shortest-path search over the maze in which squares near a dangerous ghost (and the squares the ghost is
/// heading into) cost extra, then heads for the cheapest goal: a dot, a power pellet (saved for when a ghost is
/// close, at higher skill) or a blue ghost it can still catch. `skill` sets:
///
/// - **Reaction:** it steers by what it saw up to 8 ticks ago (about a quarter of a second) at level 0, by the
///   newest view at expert; late swipes miss corners just like a person's.
/// - **Re-plan rate:** every 12 ticks at level 0, every tick at expert.
/// - **Caution:** how far around a ghost it keeps clear (1 square at level 0, 4 at expert) and how far ahead it
///   predicts a ghost's path.
/// - **Wrong turns:** at level 0 about one plan in eight takes a random turn; never at expert.
public struct MazeChaseBot: GameBot {
    public typealias Game = MazeChase

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG
    /// The newest views, oldest first (as many as the reaction delay needs).
    private var recent: [MazeChase.PublicView] = []
    private var ticksSincePlan = Int.max / 2
    /// The last turn sent, so the same swipe is not repeated every tick.
    private var lastSent: MazeChase.Direction?
    private var lastSentAt: MazeChase.Cell?
    private var lastPhase: MazeChase.Phase?

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        self.rng = GameRNG(seed: seed)
    }

    // MARK: - Skill

    /// Host ticks between seeing something and acting on it.
    public var reactionTicks: Int { skill.scaled(weakest: 8, strongest: 0) }
    /// Host ticks between plans.
    public var replanTicks: Int { max(1, skill.scaled(weakest: 12, strongest: 1)) }
    /// Squares around a dangerous ghost that cost extra.
    public var cautionRadius: Int { skill.scaled(weakest: 1, strongest: 4) }
    /// Squares ahead of a ghost (along its way) treated as where it is about to be.
    public var ghostLookahead: Int { skill.scaled(weakest: 0, strongest: 3) }
    /// Chance that a plan takes a random turn.
    public var wrongTurnChance: Double { skill.scaled(weakest: 0.12, strongest: 0) }

    // MARK: - Acting

    public mutating func act(_ context: BotContext<MazeChase>) -> BotDecision<MazeChase.Action> {
        let latest = context.publicView
        if latest.phase != lastPhase {
            // A new round or level: the chomper is back at the start; forget the old swipe.
            lastPhase = latest.phase
            lastSent = nil
            recent.removeAll()
        }
        recent.append(latest)
        if recent.count > reactionTicks + 1 { recent.removeFirst(recent.count - reactionTicks - 1) }
        guard latest.phase == .ready || latest.phase == .playing, !latest.paused else { return .wait }

        ticksSincePlan += 1
        guard ticksSincePlan >= replanTicks else { return .wait }
        ticksSincePlan = 0

        let seen = recent[0]
        guard var plan = Self.plan(seen, caution: cautionRadius, lookahead: ghostLookahead,
                                   patience: skill.level) else { return .wait }
        if wrongTurnChance > 0, Double.random(in: 0..<1, using: &rng) < wrongTurnChance {
            let maze = MazeChase.Maze.classic
            let options = MazeChase.Direction.allCases.filter {
                $0 != seen.pac.dir.opposite && maze.isCorridor(maze.neighbor(of: plan.at, $0))
            }
            if let random = rng.element(of: options) { plan.direction = random }
        }
        // Going straight on needs no swipe (unless an unwanted turn is still queued: a swipe the current way
        // cancels it). A turn is swiped once per square; a stopped chomper is always steered.
        let moving = latest.phase == .ready || recent.count < 2
            || recent[recent.count - 2].pac.x != latest.pac.x || recent[recent.count - 2].pac.y != latest.pac.y
        if moving {
            if plan.direction == seen.pac.dir && (lastSent == nil || lastSent == plan.direction) { return .wait }
            if plan.direction != seen.pac.dir && lastSent == plan.direction && lastSentAt == plan.at { return .wait }
        }
        lastSent = plan.direction
        lastSentAt = plan.at
        return .play(.turn(plan.direction, at: plan.at, swipe: true))
    }

    // MARK: - Planning

    /// A steering choice: turn `direction` on square `at`.
    struct Plan: Equatable {
        var direction: MazeChase.Direction
        var at: MazeChase.Cell
    }

    /// The best way to steer from `view`: a cheapest-path search where squares near dangerous ghosts cost extra.
    /// `patience` (0...1) is how much the pilot saves power pellets for when a ghost is close.
    static func plan(_ view: MazeChase.PublicView, caution: Int, lookahead: Int, patience: Double) -> Plan? {
        let maze = MazeChase.Maze.classic
        let w = maze.width
        func index(_ c: MazeChase.Cell) -> Int { c.row * w + c.col }
        let here = maze.cell(x: view.pac.x, y: view.pac.y)
        guard maze.isCorridor(here) else { return nil }
        let facing = view.pac.dir

        // How far past the centre of its square the chomper is, along its way.
        let dx = maze.wrappedDX(from: Double(here.col), to: view.pac.x)
        let dy = view.pac.y - Double(here.row)
        let past = Double(facing.dx) * dx + Double(facing.dy) * dy
        let ahead = maze.neighbor(of: here, facing)
        let committed = past > MazeChase.Tuning.turnGrace && maze.isCorridor(ahead)

        // Danger: steps from each square to the nearest threatening ghost (or where it is heading).
        let speed = MazeChase.Tuning.pacSpeed(level: view.level)
        var threat = Array(repeating: Int.max, count: w * maze.height)
        var queue: [MazeChase.Cell] = []
        var prey: [MazeChase.Cell] = []
        for g in view.ghosts {
            let cell = maze.cell(x: g.x, y: g.y)
            switch g.look {
            case .eyes:
                continue
            case .frightened where view.fright > 1.2:
                prey.append(cell)
                continue
            case .frightened, .normal:
                break
            }
            guard maze.isCorridor(cell) else { continue }
            if threat[index(cell)] > 0 { threat[index(cell)] = 0; queue.append(cell) }
            var c = cell
            for step in 0..<lookahead {
                guard let n = maze.neighbor(of: c, g.dir), maze.isCorridor(n) else { break }
                if threat[index(n)] > step + 1 { threat[index(n)] = step + 1; queue.append(n) }
                c = n
            }
        }
        var head = 0
        while head < queue.count {
            let c = queue[head]
            head += 1
            let d = threat[index(c)]
            guard d < caution else { continue }
            for dir in MazeChase.Direction.allCases {
                guard let n = maze.neighbor(of: c, dir), maze.isCorridor(n), threat[index(n)] > d + 1 else { continue }
                threat[index(n)] = d + 1
                queue.append(n)
            }
        }
        func cost(_ c: MazeChase.Cell) -> Int {
            let d = threat[index(c)]
            if d == 0 { return 400 }
            return d <= caution ? 1 + 40 * (caution + 1 - d) : 1
        }

        // Cheapest paths from here. The first step is limited to what the chomper can still do: once it has
        // passed the turning point it can only carry on to the next square or turn back.
        var dist = Array(repeating: Int.max, count: w * maze.height)
        var first = Array(repeating: -1, count: w * maze.height)      // direction rawValue of the first step
        var second = Array(repeating: -1, count: w * maze.height)     // the step after `ahead` (when committed)
        var heap = MinHeap()
        dist[index(here)] = 0
        for dir in MazeChase.Direction.allCases {
            if committed && dir != facing && dir != facing.opposite { continue }
            guard let n = maze.neighbor(of: here, dir), maze.isCorridor(n) else { continue }
            let c = cost(n)
            if c < dist[index(n)] {
                dist[index(n)] = c
                first[index(n)] = dir.rawValue
                second[index(n)] = -1
                heap.push(c, index(n))
            }
        }
        while let (d, i) = heap.pop() {
            guard d == dist[i] else { continue }
            let cell = MazeChase.Cell(i % w, i / w)
            for dir in MazeChase.Direction.allCases {
                guard let n = maze.neighbor(of: cell, dir), maze.isCorridor(n), n != here else { continue }
                let nd = d + cost(n)
                let j = index(n)
                if nd < dist[j] {
                    dist[j] = nd
                    first[j] = first[i]
                    second[j] = second[i] >= 0 ? second[i] : (committed && cell == ahead ? dir.rawValue : -1)
                    heap.push(nd, j)
                }
            }
        }

        // Goals: dots, power pellets and catchable blue ghosts.
        let dots = MazeChase.PelletBits.bits(fromHex: view.pellets, count: maze.pellets.count)
        let nearestThreat = threat[index(here)]
        var best: (score: Double, index: Int)?
        func consider(_ cell: MazeChase.Cell, bonus: Double) {
            let d = dist[index(cell)]
            guard d != Int.max, first[index(cell)] >= 0 else { return }
            let score = Double(d) - bonus
            if best == nil || score < best!.score { best = (score, index(cell)) }
        }
        for (i, cell) in maze.pellets.enumerated() where dots.indices.contains(i) && dots[i] { consider(cell, bonus: 0) }
        for i in view.powers where maze.powerPellets.indices.contains(i) {
            // With a ghost close, a power pellet is the best place to be; otherwise a patient player saves it.
            let closeGhost = nearestThreat <= caution + 2
            consider(maze.powerPellets[i], bonus: closeGhost ? 12 : -14 * patience)
        }
        for cell in prey {
            let steps = dist[index(cell)] == Int.max ? 99 : dist[index(cell)]
            // Only worth it if the fright will last until we get there.
            if Double(steps) / speed < view.fright - 0.8 { consider(cell, bonus: 10) }
        }
        guard let goal = best else {
            // Nothing to eat (or nothing reachable): go where the ghosts are furthest away.
            let options = MazeChase.Direction.allCases.compactMap { dir -> (MazeChase.Direction, Int)? in
                guard let n = maze.neighbor(of: here, dir), maze.isCorridor(n) else { return nil }
                return (dir, threat[index(n)])
            }
            guard let away = options.max(by: { $0.1 < $1.1 }) else { return nil }
            return Plan(direction: away.0, at: here)
        }
        guard let firstDir = MazeChase.Direction(rawValue: first[goal.index]) else { return nil }
        if committed, firstDir == facing, let ahead, let turn = MazeChase.Direction(rawValue: second[goal.index]) {
            return Plan(direction: turn, at: ahead)
        }
        return Plan(direction: firstDir, at: here)
    }
}

/// A small binary min-heap of (priority, value) pairs for the planner's search.
struct MinHeap {
    private var items: [(Int, Int)] = []

    mutating func push(_ priority: Int, _ value: Int) {
        items.append((priority, value))
        var i = items.count - 1
        while i > 0 {
            let parent = (i - 1) / 2
            guard items[i].0 < items[parent].0 else { break }
            items.swapAt(i, parent)
            i = parent
        }
    }

    mutating func pop() -> (Int, Int)? {
        guard let top = items.first else { return nil }
        let last = items.removeLast()
        guard !items.isEmpty else { return top }
        items[0] = last
        var i = 0
        while true {
            let l = 2 * i + 1, r = l + 1
            var m = i
            if l < items.count && items[l].0 < items[m].0 { m = l }
            if r < items.count && items[r].0 < items[m].0 { m = r }
            guard m != i else { break }
            items.swapAt(i, m)
            i = m
        }
        return top
    }
}
