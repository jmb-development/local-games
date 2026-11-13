import Foundation

// The layout maths of the kitchen room backdrop (`KitchenRoom`, iOS only): where the walls stand, how cabinet runs
// split into doors and where the counter props go. Platform independent so it is unit-tested; the entities are
// built in `Kitchen/KitchenRoom.swift`.

/// Which walls a kitchen room puts round the play area. The camera is assumed to look toward -Z (yaw 0).
public enum KitchenRoomEnclosure: Sendable, Hashable, CaseIterable {
    /// One long back wall behind the play area (fixed tabletop cameras).
    case back
    /// Back wall plus left and right walls (a camera that pans or swings a little).
    case backAndSides
    /// Four walls (a camera that turns all the way round, such as a chase camera).
    case all
}

/// Room layout maths. Sizes are real centimetres times the room's `unit` (scene units per cm) unless noted.
public enum KitchenRoomPlan {
    /// Real-world sizes of the room's parts, in centimetres.
    public enum Size {
        /// Counter slab thickness.
        public static let counterThickness: Float = 4
        /// Tiled backsplash height above the counter (up to the wall cabinets).
        public static let backsplash: Float = 55
        /// Wall cabinets: bottom above the counter, height and depth.
        public static let cabinetBottom: Float = 55
        public static let cabinetHeight: Float = 75
        public static let cabinetDepth: Float = 33
        /// Preferred cabinet door width.
        public static let doorWidth: Float = 50
        /// Wall height above the counter.
        public static let wallHeight: Float = 165
        /// The window: width, sill and top above the counter.
        public static let windowWidth: Float = 110
        public static let windowBottom: Float = 66
        public static let windowTop: Float = 142
        /// Plain wall kept clear either side of the window before the cabinets start.
        public static let windowClearance: Float = 22
        /// Depth of the counter strip along a wall that the props stand on.
        public static let propStrip: Float = 40
        /// Gap between props along a wall.
        public static let propSpacing: Float = 34
        /// Smallest gap allowed between the play area and a wall (the prop strip plus a little air).
        public static let minimumWallGap: Float = 46
    }

    /// Which side a wall stands on.
    public enum Side: Sendable, Hashable, CaseIterable {
        case back, left, right, front
    }

    /// One wall: it runs along its local +X, centred on `centre` (x, z in the room's frame), and faces into the
    /// room along its local +Z after turning by `yaw` about +Y.
    public struct Wall: Sendable, Hashable {
        /// Which side.
        public let side: Side
        /// Middle of the wall's foot (x, z), scene units, relative to the play area's centre.
        public let centre: SIMD2<Float>
        /// Rotation about +Y that turns local +Z (into the room) to face the play area.
        public let yaw: Float
        /// Length along the wall, scene units.
        public let length: Float
        /// How far in from each end (local -X end, +X end) the cabinets and props stop, so corners do not
        /// collide with the neighbouring wall's cabinets.
        public let insetStart: Float
        public let insetEnd: Float
        /// The back wall carries the window.
        public var hasWindow: Bool { side == .back }
    }

    /// The gap between the play area and the walls: the caller's `requested` gap, never less than the prop strip
    /// (`minimumWallGap` cm).
    public static func wallGap(requested: Float?, halfExtent: SIMD2<Float>, unit: Float) -> Float {
        let minimum = Size.minimumWallGap * unit
        let fallback = max(minimum, 0.12 * max(halfExtent.x, halfExtent.y))
        return max(requested ?? fallback, minimum)
    }

    /// The walls for a play area of `halfExtent` (x, z) with `gap` to each wall. A lone back wall reaches
    /// `sideReach` past the play area at each end so its ends stay off screen.
    public static func walls(halfExtent: SIMD2<Float>, gap: Float, enclosure: KitchenRoomEnclosure, unit: Float,
                             sideReach: Float? = nil) -> [Wall] {
        let dx = halfExtent.x + gap, dz = halfExtent.y + gap
        let corner = Size.cabinetDepth * unit
        switch enclosure {
        case .back:
            let reach = sideReach ?? max(halfExtent.x, 250 * unit)
            return [Wall(side: .back, centre: [0, -dz], yaw: 0, length: 2 * (dx + reach), insetStart: 0, insetEnd: 0)]
        case .backAndSides:
            // The side walls run from the back wall forward past the play area by the same reach as its depth.
            let sideLength = 2 * dz + 2 * halfExtent.y
            let sideCentreZ = -dz + sideLength / 2
            return [
                Wall(side: .back, centre: [0, -dz], yaw: 0, length: 2 * dx, insetStart: 0, insetEnd: 0),
                // The left wall faces +x; turned by +pi/2 its local +X runs toward -z, so its back corner is its
                // +X end (and the other way round for the right wall). See `localToRoom`.
                Wall(side: .left, centre: [-dx, sideCentreZ], yaw: .pi / 2, length: sideLength,
                     insetStart: 0, insetEnd: corner),
                Wall(side: .right, centre: [dx, sideCentreZ], yaw: -.pi / 2, length: sideLength,
                     insetStart: corner, insetEnd: 0),
            ]
        case .all:
            return [
                Wall(side: .back, centre: [0, -dz], yaw: 0, length: 2 * dx, insetStart: 0, insetEnd: 0),
                Wall(side: .left, centre: [-dx, 0], yaw: .pi / 2, length: 2 * dz, insetStart: corner, insetEnd: corner),
                Wall(side: .right, centre: [dx, 0], yaw: -.pi / 2, length: 2 * dz, insetStart: corner, insetEnd: corner),
                Wall(side: .front, centre: [0, dz], yaw: .pi, length: 2 * dx, insetStart: 0, insetEnd: 0),
            ]
        }
    }

    /// A point given in a wall's local frame (x along the wall, z into the room) in the room's frame (x, z):
    /// the same turn RealityKit applies to an entity with `orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])`.
    public static func localToRoom(_ wall: Wall, x: Float, z: Float) -> SIMD2<Float> {
        let c = cos(wall.yaw), s = sin(wall.yaw)
        // Rotation about +Y: x' = x cos + z sin, z' = -x sin + z cos.
        return wall.centre + SIMD2<Float>(x * c + z * s, -x * s + z * c)
    }

    /// The stretches (local x ranges) of a wall that carry wall cabinets: the whole run between the insets, less
    /// the window and its clearance on the back wall. Stretches shorter than half a door are dropped.
    public static func cabinetRuns(for wall: Wall, unit: Float) -> [ClosedRange<Float>] {
        let start = -wall.length / 2 + wall.insetStart, end = wall.length / 2 - wall.insetEnd
        guard end > start else { return [] }
        var runs: [ClosedRange<Float>] = []
        if wall.hasWindow {
            let half = (Size.windowWidth / 2 + Size.windowClearance) * unit
            if -half > start { runs.append(start...min(-half, end)) }
            if half < end { runs.append(max(half, start)...end) }
        } else {
            runs.append(start...end)
        }
        let shortest = Size.doorWidth * unit / 2
        return runs.filter { $0.upperBound - $0.lowerBound >= shortest }
    }

    /// Splits a run of `length` into equal doors close to `target` wide (at least one).
    public static func doorWidths(length: Float, target: Float) -> [Float] {
        guard length > 0, target > 0 else { return [] }
        let n = max(1, Int((length / target).rounded()))
        return Array(repeating: length / Float(n), count: n)
    }

    /// Prop positions (local x) along a wall: every `spacing` between the insets, starting half a spacing in,
    /// skipping the window's middle on the back wall (the sink side stays clear) and stopping at `limit`.
    public static func propSlots(for wall: Wall, unit: Float, spacing: Float? = nil, limit: Int = 24) -> [Float] {
        let step = spacing ?? Size.propSpacing * unit
        guard step > 0 else { return [] }
        let start = -wall.length / 2 + wall.insetStart + step / 2
        let end = wall.length / 2 - wall.insetEnd - step / 2
        guard end >= start else { return [] }
        let windowHalf = Size.windowWidth / 2 * unit * 0.6
        var slots: [Float] = []
        var x = start
        while x <= end + 1e-3, slots.count < limit {
            if !(wall.hasWindow && abs(x) < windowHalf) { slots.append(x) }
            x += step
        }
        return slots
    }
}
