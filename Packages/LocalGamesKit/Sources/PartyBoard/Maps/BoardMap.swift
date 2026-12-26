import Foundation

/// One Placemat Party map as data: its spaces and how they join up, where golden spoons, shops and the thief stand,
/// and what the map does to people. The rules and the 3D stage (`Views/Stage/MapStage.swift`) read any map the same
/// way; a new one is a new value of this (`BoardMap+Counter.swift`) and its scenery.
///
/// The scene's frame: one unit is a centimetre, y is up and the camera looks from +z toward -z. A space's `position` is
/// the middle of what it stands on (the counter, a board, a shelf); its piece is drawn on top.
public struct BoardMap: Sendable, Identifiable {
    /// What landing on a space does.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Where everyone begins: a folded napkin.
        case start
        /// A cookie: take crumbs.
        case crumbs
        /// A saucer of spilled jam: lose crumbs.
        case spill
        /// A lunch bag: an item.
        case bag
        /// Salt and pepper: a duel with a rival.
        case duel
        /// The map's own trick (on the counter, the tap).
        case trick
        /// A fortune cookie: something good, bad or odd.
        case fortune
    }

    /// How a piece gets from one space to the next.
    public enum Step: Sendable, Hashable {
        /// Hopping along the dotted line.
        case hop
        /// Thrown up by something (a toaster), no line drawn.
        case launch
        /// Sliding down something (a tea towel), no line drawn.
        case slide
    }

    public struct Exit: Sendable, Hashable {
        public let to: Int
        public let step: Step
    }

    public struct Space: Sendable, Identifiable {
        /// Its place in `spaces`.
        public let id: Int
        public let kind: Kind
        public let position: SIMD3<Double>
        /// The ways on: one, or at a fork two.
        public var exits: [Exit]
        /// On a surface the map's trick washes clean (the counter's spoon bridge).
        public let isRisky: Bool

        public var isFork: Bool { exits.count > 1 }
    }

    /// What the map does to people when someone lands on its trick space. It is always told one turn ahead.
    public enum Trick: Sendable, Hashable {
        /// Everyone on a risky space is carried off to `to`, and traps there are washed away.
        case wash(to: Int)
    }

    /// Something with a place of its own beside a space: a golden spoon's stand, the shop, the thief. A piece passing
    /// or landing on `space` meets it.
    public struct Stop: Sendable, Hashable {
        public let space: Int
        public let position: SIMD3<Double>
        /// Which way it faces, radians about +y (0 faces the camera).
        public let yaw: Double

        public init(space: Int, position: SIMD3<Double>, yaw: Double = 0) {
            self.space = space
            self.position = position
            self.yaw = yaw
        }
    }

    /// What a way at a fork is called.
    public struct Sign: Sendable, Hashable {
        public let title: String
        public let symbol: String
    }

    public let id: String
    public let name: String
    public let spaces: [Space]
    /// Where the golden spoon can stand. It starts at the first and moves when it is bought.
    public let spoonStops: [Stop]
    public let shops: [Stop]
    public let thieves: [Stop]
    public let trick: Trick
    /// The ways at forks, by the space each starts with.
    public let signs: [Int: Sign]
    /// The middle and half size (x, z) of what the whole-map shot holds.
    public let centre: SIMD3<Double>
    public let half: SIMD2<Double>

    public subscript(_ id: Int) -> Space { spaces[id] }

    /// Every map, by id; the state and the views carry the id.
    public static let all: [BoardMap] = [.counter]
    public static func named(_ id: String) -> BoardMap { all.first { $0.id == id } ?? .counter }

    /// Seconds a piece takes over one step.
    public static func seconds(_ step: Step) -> TimeInterval {
        switch step {
        case .hop: return 0.28
        case .launch, .slide: return 0.95
        }
    }

    /// The way from `space` to `next`, if they join.
    public func exit(from space: Int, to next: Int) -> Exit? { spaces[space].exits.first { $0.to == next } }

    /// Seconds it takes to walk `path`.
    public func seconds(along path: [Int]) -> TimeInterval {
        zip(path, path.dropFirst()).reduce(0) { $0 + Self.seconds(exit(from: $1.0, to: $1.1)?.step ?? .hop) }
    }

    /// How many hops from `start` until a piece first arrives at `goal` by the shortest way; standing on it already
    /// counts a whole trip round. Nil if it can't be reached.
    public func hops(from start: Int, to goal: Int) -> Int? {
        var seen: Set<Int> = [], edge = [start], steps = 0
        while !edge.isEmpty {
            steps += 1
            var next: [Int] = []
            for id in edge {
                for exit in spaces[id].exits where !seen.contains(exit.to) {
                    if exit.to == goal { return steps }
                    seen.insert(exit.to)
                    next.append(exit.to)
                }
            }
            edge = next
        }
        return nil
    }

    /// Hops to `goal` going out of `start` by `exit`.
    public func hops(from start: Int, by exit: Exit, to goal: Int) -> Int? {
        exit.to == goal ? 1 : hops(from: exit.to, to: goal).map { $0 + 1 }
    }

    // MARK: Writing a map

    /// Joins runs of spaces into a map's spaces: each run is a line of spaces hopping one to the next.
    struct Builder {
        private(set) var spaces: [Space] = []

        /// Adds a line of spaces and returns their ids. `loops` joins the last back to the first.
        @discardableResult
        mutating func line(_ stops: [(Kind, SIMD3<Double>)], loops: Bool = false, risky: Bool = false) -> [Int] {
            let first = spaces.count, last = first + stops.count - 1
            for (k, stop) in stops.enumerated() {
                let id = first + k
                let exits = id < last ? [Exit(to: id + 1, step: .hop)] : loops ? [Exit(to: first, step: .hop)] : []
                spaces.append(Space(id: id, kind: stop.0, position: stop.1, exits: exits, isRisky: risky))
            }
            return Array(first...last)
        }

        /// Adds a way on from `from` to `to`.
        mutating func join(_ from: Int, to: Int, _ step: Step = .hop) {
            spaces[from].exits.append(Exit(to: to, step: step))
        }
    }
}
