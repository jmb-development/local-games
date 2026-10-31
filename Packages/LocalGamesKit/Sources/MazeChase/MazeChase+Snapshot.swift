import Foundation
import GameCore
import RealtimeKit

extension MazeChase {
    /// How a ghost is drawn.
    public enum GhostLook: Int, Codable, Sendable, Hashable {
        case normal = 0
        /// Blue and edible (flashes white near the end; see `MazeChase.isFlashing(fright:)`).
        case frightened = 1
        /// Eaten: only the eyes, heading home.
        case eyes = 2
    }

    /// The player's chomper in a snapshot. Encoded as `[x, y, dir, mouth]`.
    public struct PacView: Codable, Sendable, Equatable {
        public var x: Double
        public var y: Double
        public var dir: Direction
        /// Chomp phase in `[0, 1)`: 0 closed, 0.5 wide open.
        public var mouth: Double

        public init(x: Double, y: Double, dir: Direction, mouth: Double) {
            self.x = x
            self.y = y
            self.dir = dir
            self.mouth = mouth
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            x = try c.decode(Double.self)
            y = try c.decode(Double.self)
            dir = try c.decode(Direction.self)
            mouth = try c.decode(Double.self)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(x)
            try c.encode(y)
            try c.encode(dir)
            try c.encode(mouth)
        }
    }

    /// One ghost in a snapshot. Encoded as `[x, y, look, kind, dir]`.
    public struct GhostView: Codable, Sendable, Equatable {
        public var x: Double
        public var y: Double
        public var look: GhostLook
        public var kind: GhostKind
        public var dir: Direction

        public init(x: Double, y: Double, look: GhostLook, kind: GhostKind, dir: Direction) {
            self.x = x
            self.y = y
            self.look = look
            self.kind = kind
            self.dir = dir
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            x = try c.decode(Double.self)
            y = try c.decode(Double.self)
            look = try c.decode(GhostLook.self)
            kind = try c.decode(GhostKind.self)
            dir = try c.decode(Direction.self)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(x)
            try c.encode(y)
            try c.encode(look)
            try c.encode(kind)
            try c.encode(dir)
        }
    }

    /// Seconds per simulation step: the spacing of `PublicView.tick` (pass it as `SnapshotBuffer.tickInterval`).
    public static var stepInterval: Double { 1 / Tuning.simulationRate }

    /// How far behind the newest snapshot the board is drawn (`SnapshotBuffer.delay`). Maze Chase is always solo,
    /// so snapshots come from this same phone at a steady 30 Hz: a little under two snapshot intervals is enough
    /// to always have a pair to interpolate between, and every millisecond less makes steering feel more direct
    /// (at 7 squares a second, 100 ms is most of a square).
    public static let renderDelay = 0.06

    // MARK: Client-side helpers (rendering and input; no game rules)

    /// Snapshot interpolation for `SnapshotBuffer.sample`: positions glide from `a` to `b` (the short way through
    /// the tunnel; teleports such as a respawn snap), everything else comes from the newer snapshot `b`.
    /// Across a phase change (a reset after losing a life, a new level) nothing glides: `b` is shown as is.
    public static func interpolate(_ a: PublicView, _ b: PublicView, _ t: Double) -> PublicView {
        guard a.phase == b.phase, a.level == b.level else { return b }
        let maze = Maze.classic
        var out = b
        let p = lerpPosition(maze, ax: a.pac.x, ay: a.pac.y, bx: b.pac.x, by: b.pac.y, t)
        out.pac.x = p.x
        out.pac.y = p.y
        out.pac.mouth = lerpPhase(a.pac.mouth, b.pac.mouth, t)
        if a.ghosts.count == b.ghosts.count {
            for i in b.ghosts.indices where a.ghosts[i].kind == b.ghosts[i].kind {
                let g = lerpPosition(maze, ax: a.ghosts[i].x, ay: a.ghosts[i].y,
                                     bx: b.ghosts[i].x, by: b.ghosts[i].y, t)
                out.ghosts[i].x = g.x
                out.ghosts[i].y = g.y
            }
        }
        out.phaseTime = Easing.lerp(a.phaseTime, b.phaseTime, t)
        out.fright = Easing.lerp(a.fright, b.fright, t)
        return out
    }

    /// Wrap-aware position interpolation. A jump of more than 2 squares is a teleport: show `b` at once.
    static func lerpPosition(_ maze: Maze, ax: Double, ay: Double, bx: Double, by: Double,
                             _ t: Double) -> (x: Double, y: Double) {
        let dx = maze.wrappedDX(from: ax, to: bx)
        let dy = by - ay
        guard abs(dx) + abs(dy) <= 2 else { return (bx, by) }
        return (maze.wrapX(ax + dx * t), ay + dy * t)
    }

    /// Interpolates a `[0, 1)` cyclic phase forwards.
    static func lerpPhase(_ a: Double, _ b: Double, _ t: Double) -> Double {
        var target = b
        if target < a { target += 1 }
        let v = (a + (target - a) * t).truncatingRemainder(dividingBy: 1)
        return v < 0 ? v + 1 : v
    }

    /// Half the mouth opening in radians for a chomp phase (0.5 = widest).
    public static func mouthHalfAngle(phase: Double) -> Double {
        let open = 1 - abs(2 * phase.truncatingRemainder(dividingBy: 1) - 1)
        return Double.pi * (0.03 + 0.22 * Easing.clamp01(open))
    }

    /// True while a frightened ghost should be drawn white: it blinks during the last two seconds of fright.
    public static func isFlashing(fright: Double) -> Bool {
        guard fright > 0, fright < Tuning.flashWarning else { return false }
        return Int((fright * 5).rounded(.down)) % 2 == 0
    }

    /// 0 → 1 over the death animation.
    public static func dyingProgress(phaseTime: Double) -> Double {
        Easing.clamp01(1 - phaseTime / Tuning.dyingTime)
    }

    /// The square size (points) that fits the whole maze, its inner margin (0.35 squares a side) and a fixed
    /// `frame` of points around it into `width` × `height`; rounded down to half points, never below 4.
    public static func tileSize(fittingWidth width: Double, height: Double, frame: Double = 12) -> Double {
        let maze = Maze.classic
        let w = (width - frame) / (Double(maze.width) + 0.7)
        let h = (height - frame) / (Double(maze.height) + 0.7)
        let t = (min(w, h) * 2).rounded(.down) / 2
        return t.isFinite ? max(4, t) : 4
    }

    /// Dots (small and power) still in the maze.
    public static func dotsLeft(_ view: PublicView) -> Int {
        PelletBits.count(inHex: view.pellets) + view.powers.count
    }

    /// True while the ghosts are blue and the round is running (the HUD shows the fright ring then).
    public static func ghostsAreScared(_ view: PublicView) -> Bool {
        view.fright > 0 && view.phase == .playing && !view.paused
    }

    /// The HUD banner: what is happening and what to do now. `best` is the best score saved on this phone before
    /// this game started (0 when there is none).
    /// `showsPad`: the arrow pad is on screen, so the first READY line mentions it as well as swiping.
    public static func statusText(_ view: PublicView, best: Int, showsPad: Bool = false) -> String {
        if view.paused { return "Paused" }
        let beatBest = best > 0 && view.score > best
        switch view.phase {
        case .ready:
            if view.level == 1 && view.score == 0 {
                let how = showsPad ? "Use the arrows or swipe" : "Swipe to steer"
                return best > 0 ? "\(how) — beat \(formatted(best))!" : "\(how) — eat every dot!"
            }
            return view.lives == 1 ? "Last life — get ready!" : "Get ready!"
        case .playing:
            if ghostsAreScared(view) { return "The ghosts are scared — chase them!" }
            let dots = dotsLeft(view)
            if dots <= 10 { return "Only \(dots) \(dots == 1 ? "dot" : "dots") left!" }
            return beatBest ? "New best score — keep going!" : "Eat the dots, dodge the ghosts!"
        case .dying:
            if view.lives == 0 { return "Caught! No lives left" }
            return "Caught! \(view.lives) \(view.lives == 1 ? "life" : "lives") left"
        case .levelClear:
            return "Level \(view.level) cleared!"
        case .gameOver:
            return beatBest ? "New best — \(formatted(view.score)) points!" : "Game over — \(formatted(view.score)) points"
        }
    }

    /// The SF Symbol shown in the HUD banner next to `statusText`.
    public static func statusSymbol(_ view: PublicView) -> String {
        if view.paused { return "pause.fill" }
        switch view.phase {
        case .ready: return "flag.fill"
        case .playing: return ghostsAreScared(view) ? "bolt.fill" : "hand.draw.fill"
        case .dying: return "heart.slash.fill"
        case .levelClear: return "star.fill"
        case .gameOver: return "flag.checkered"
        }
    }

    /// The direction of a swipe of (`dx`, `dy`) points, or `nil` if it is shorter than `threshold`. The arrow pad
    /// uses it too, with the touch's offset from the pad's centre and a small dead zone as the threshold.
    /// With `dominance` above 1, the longer axis must be at least that many times the shorter one, so a short
    /// diagonal wobble steers nowhere instead of the wrong way.
    public static func swipeDirection(dx: Double, dy: Double, threshold: Double,
                                      dominance: Double = 1) -> Direction? {
        guard dx.isFinite, dy.isFinite, max(abs(dx), abs(dy)) >= threshold else { return nil }
        guard max(abs(dx), abs(dy)) >= dominance * min(abs(dx), abs(dy)) else { return nil }
        if abs(dx) > abs(dy) { return dx > 0 ? .right : .left }
        return dy > 0 ? .down : .up
    }

    /// Turns one continuous drag into steering commands: a new direction is reported each time the finger travels
    /// `threshold` points a new way, so drawing an "L" steers twice. Keep one per gesture; `reset()` when it ends.
    /// The threshold is short so a flick steers early in its travel (at full speed the chomper covers a square in
    /// about 140 ms); the dominance rule keeps that short distance from misreading a diagonal.
    public struct SwipeTracker: Sendable, Equatable {
        /// Points of travel before a swipe steers (the drag gesture's minimum distance sits just below it).
        public static let defaultThreshold = 14.0
        /// How much longer the steering axis must be than the other one.
        public static let dominance = 1.3

        public var threshold: Double
        private var anchor = Vec2.zero
        private var last: Direction?

        public init(threshold: Double = SwipeTracker.defaultThreshold) { self.threshold = threshold }

        /// Feed the drag's total translation; returns a direction when one should be sent.
        public mutating func update(translation: Vec2) -> Direction? {
            let delta = translation - anchor
            guard let dir = MazeChase.swipeDirection(dx: delta.x, dy: delta.y, threshold: threshold,
                                                     dominance: Self.dominance) else { return nil }
            anchor = translation
            guard dir != last else { return nil }
            last = dir
            return dir
        }

        public mutating func reset() {
            anchor = .zero
            last = nil
        }
    }
}
