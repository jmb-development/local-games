import Foundation
import GameCore
import RealtimeKit

// MARK: - Table objects and orbiters (Foundation)

extension PerkDuel {
    /// What a table object is (`fx` kind on the wire, spec §3.1).
    public enum TableObjectKind: Int, Codable, Sendable {
        case decoy = 0, whirlpool = 1, saltMill = 2, pepperCloud = 3
        /// Cutting boards at 0°, 45°, 90°, 135°.
        case board0 = 4, board45 = 5, board90 = 6, board135 = 7
        case sousChef = 8
        case mineArming = 10, mineArmed = 11
        case coaster = 12

        public var isBoard: Bool { (4...7).contains(rawValue) }

        /// The board for a direction (snapped to 45°, perpendicular boards are the package's choice).
        public static func board(angle: Double) -> TableObjectKind {
            var k = Int((angle / (.pi / 4)).rounded()) % 4
            if k < 0 { k += 4 }
            return TableObjectKind(rawValue: 4 + k)!
        }
    }

    /// A thing on the table made by a perk: decoys, whirlpools, mills, clouds, boards, the sous chef, mines,
    /// coasters. Kept in `State.objects` in creation order; at most `Tuning.maxObjects`.
    public struct TableObject: Codable, Sendable, Equatable {
        public var kind: TableObjectKind
        public var pos: Vec2
        /// Seat of the fighter who made it.
        public var owner: Int
        /// Seconds left (Foundation counts it down and removes it at 0; use a big number for "this round").
        public var life: Double
        /// Hit points or soak count, package-defined.
        public var hp: Double = 0
        /// Free package value (a timer, a counter…).
        public var data: Double = 0
        public var vel: Vec2 = .zero
        /// Size for pea catching (and drawing hints).
        public var radius: Double = 10
        /// Rival peas touching it call `onObjectStruck` (decoys, coasters, mills, the sous chef, mines).
        public var catchesPeas = false
        /// Creation number (oldest first).
        public var serial = 0

        public init(kind: TableObjectKind, pos: Vec2, owner: Int, life: Double, hp: Double = 0, radius: Double = 10,
                    catchesPeas: Bool = false) {
            self.kind = kind; self.pos = pos; self.owner = owner; self.life = life; self.hp = hp
            self.radius = radius; self.catchesPeas = catchesPeas
        }

        /// Cutting boards are full obstacles for peas and fighters (merged after the clutter).
        public var isObstacle: Bool { kind.isBoard }

        /// A board as clutter: a 44 × 8 capsule through `pos` at its angle.
        public var obstacle: Obstacle? {
            guard kind.isBoard else { return nil }
            return Obstacle.board(at: pos, angle: Double(kind.rawValue - 4) * .pi / 4)
        }
    }

    /// Adds an object, evicting the creator's oldest (then the oldest overall) when the table is full.
    static func addObject(_ state: inout State, _ object: TableObject) {
        if state.objects.count >= Tuning.maxObjects {
            let k = state.objects.firstIndex { $0.owner == object.owner } ?? 0
            let gone = state.objects.remove(at: k)
            for p in perkPackages { p.onObjectRemoved(&state, gone) }
        }
        var o = object
        o.serial = state.nextObjectSerial
        state.nextObjectSerial += 1
        state.objects.append(o)
    }

    /// Ages every object and removes the expired ones (in order).
    static func tickObjects(_ state: inout State) {
        var k = 0
        while k < state.objects.count {
            state.objects[k].life -= dt
            state.objects[k].pos += state.objects[k].vel * dt
            if state.objects[k].life <= 0 {
                let gone = state.objects.remove(at: k)
                for p in perkPackages { p.onObjectRemoved(&state, gone) }
            } else {
                k += 1
            }
        }
    }

    // MARK: Orbiters

    /// Lazy Susan spin rate (rad/s).
    public static let orbiterSpin: Double = 5.24

    /// Angle of orbiter `k` of `n` for the fighter in `seat` at host step `tick` (`state.clock.tick` on the
    /// host, `view.tick` on phones), so phones draw them exactly where the host has them.
    public static func orbiterAngle(tick: Int, k: Int, of n: Int, seat: Int) -> Double {
        Double(tick) * Tuning.dt * orbiterSpin + Double(k) * 2 * .pi / Double(max(n, 1)) + Double(seat) * 0.5
    }

    /// Centres of `n` orbiters at `distance` around `center`.
    public static func orbiterPositions(center: Vec2, distance: Double, tick: Int, n: Int, seat: Int) -> [Vec2] {
        (0..<max(n, 0)).map { center + Vec2(angle: orbiterAngle(tick: tick, k: $0, of: n, seat: seat), length: distance) }
    }

    /// Swept test: did a circle moving from `a` to `b` touch a circle at `c` of radius `r`?
    public static func sweptTouch(_ a: Vec2, _ b: Vec2, radius: Double, _ c: Vec2, _ r: Double) -> Bool {
        Collision.distanceToSegment(c, a, b) <= radius + r
    }
}

extension PerkDuel.Obstacle {
    /// A cutting board: a capsule 44 long and 8 thick.
    static func board(at center: Vec2, angle: Double) -> PerkDuel.Obstacle {
        PerkDuel.Obstacle(kind: .cuttingBoard, center: center, radius: 4, half: .zero,
                          axis: Vec2(angle: angle, length: 18))
    }
}
