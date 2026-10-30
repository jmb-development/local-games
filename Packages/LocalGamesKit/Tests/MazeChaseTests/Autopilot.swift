import GameCore
@testable import MazeChase

/// A simple bot that plays like a decent kid: it heads for the nearest dot (or a blue ghost) by breadth-first
/// search and avoids squares near dangerous ghosts. It only reads the public view, like a real player.
struct Autopilot {
    /// How many squares around a dangerous ghost it treats as blocked.
    var caution: Int = 2

    func decide(_ view: MC.PublicView) -> MC.Direction? {
        let m = MC.Maze.classic
        let here = m.cell(x: view.pac.x, y: view.pac.y)
        let dots = MC.PelletBits.bits(fromHex: view.pellets, count: m.pellets.count)
        var danger = Set<MC.Cell>()
        var prey = Set<MC.Cell>()
        for g in view.ghosts {
            let c = m.cell(x: g.x, y: g.y)
            switch g.look {
            case .eyes: continue
            case .frightened where view.fright > 1: prey.insert(c)
            default:
                // Everything within `caution` steps of the ghost is off limits.
                var frontier = [c]
                danger.insert(c)
                for _ in 0..<caution {
                    var next: [MC.Cell] = []
                    for f in frontier {
                        for d in MC.Direction.allCases {
                            if let n = m.neighbor(of: f, d), m.isCorridor(n), danger.insert(n).inserted { next.append(n) }
                        }
                    }
                    frontier = next
                }
            }
        }
        func isGoal(_ c: MC.Cell) -> Bool {
            if prey.contains(c) { return true }
            if let i = m.pelletIndex(at: c), dots[i] { return true }
            if let i = m.powerIndex(at: c), view.powers.contains(i) { return true }
            return false
        }
        // Breadth-first search, remembering the first step.
        var first: [MC.Cell: MC.Direction] = [:]
        var queue: [MC.Cell] = []
        for d in MC.Direction.allCases {
            guard let n = m.neighbor(of: here, d), m.isCorridor(n), !danger.contains(n) else { continue }
            if first[n] == nil { first[n] = d; queue.append(n) }
        }
        var head = 0
        while head < queue.count {
            let c = queue[head]
            head += 1
            if isGoal(c) { return first[c] }
            for d in MC.Direction.allCases {
                guard let n = m.neighbor(of: c, d), m.isCorridor(n), !danger.contains(n), n != here,
                      first[n] == nil else { continue }
                first[n] = first[c]
                queue.append(n)
            }
        }
        // Nowhere safe to go: run away from the nearest danger, or keep going.
        return queue.last.flatMap { first[$0] }
    }
}
