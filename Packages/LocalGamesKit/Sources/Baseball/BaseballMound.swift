import Foundation

/// The pitcher's mound: a chocolate-chip cookie lying on the bread board, as numbers (the scene builds it from
/// these, `SpoonBallScene.makeMound`), so its size is unit-tested and the cameras frame the real thing.
///
/// Drawing only: the rules never see the cookie (the pitcher's spot, `Baseball.fielderHomes[0]`, and every
/// distance stay as they are). It is designed twice, like the close shots (`SpoonBallFraming.designed`):
///
/// - **Today** (the people at 1.0): exactly the kitchen kit's 7 cm cookie at kit unit 1.2 (`KitchenProps.cookie`):
///   4.2 in radius, 1.08 thick, six chips 0.84 x 0.42 x 0.72.
/// - **At the toy scale** (the people at 0.4, 2.4 to the cap): the playtest found that cookie oversized, a slab
///   nearly half a person thick whose chips were as big as the pitcher's legs, filling the pitcher's view; and
///   then the next cookie (2.6 in radius, 0.45 thick) still "a tad oversized". The toy cookie is 2.0 in radius
///   (about one and two thirds people's height across: a toy mound the pitcher stands in the middle of, with a
///   stride's room all round, not a stage), 0.36 thick (about a seventh of a person, so the pitcher stands on it
///   rather than up on a step), with ten small chips a little under a shoe across (0.26), spread over the top so
///   it still reads as a chocolate-chip cookie from the batting shot 22 units off.
public enum SpoonBallMound {
    typealias F = SpoonBallFraming

    /// The cookie's radius (world units).
    public static var radius: Float { F.designed(4.2, toy: 2.0) }
    /// How thick it is: its top is this far above the board (`SpoonBallFraming.moundTop`).
    public static var thickness: Float { F.designed(1.08, toy: 0.36) }

    /// One chocolate chip: where its middle sits on the cookie's top (x, z from the cookie's middle, before the
    /// cookie's turn), and its size (width, height, depth). Each is a rounded box half sunk into the top.
    public struct Chip: Sendable, Hashable {
        public var spot: SIMD2<Float>
        public var size: SIMD3<Float>
    }

    /// Today's six chips, as the kitchen kit lays them out (cm at unit 1.2).
    static let todaySpots: [SIMD2<Float>] = [[1.4, 0.6], [-1.2, 1.5], [-0.4, -1.8], [1.8, -1.4], [-2.2, -0.4], [0.3, 0.2]]
    static let todaySize: SIMD3<Float> = [0.7, 0.35, 0.6]
    static let todayUnit: Float = 1.2

    /// The toy cookie's ten chips, as fractions of its radius: two rings and a middle one, turned so no two line
    /// up from the plate.
    static let toySpots: [SIMD2<Float>] = [[0.62, 0.18], [0.12, 0.66], [-0.55, 0.40], [-0.60, -0.28], [-0.05, -0.68],
                                           [0.52, -0.46], [0.24, -0.08], [-0.22, 0.16], [0.80, -0.10], [-0.30, -0.78]]
    /// A toy chip's size: a little under a toy shoe across.
    static let toyChip: SIMD3<Float> = [0.26, 0.12, 0.22]

    /// The chips to draw: today's kit chips exactly at today's size, the toy cookie's otherwise.
    public static var chips: [Chip] {
        if F.toyShare <= 0 {
            return todaySpots.map { Chip(spot: $0 * todayUnit, size: todaySize * todayUnit) }
        }
        return toySpots.map { Chip(spot: $0 * radius, size: toyChip) }
    }

    /// The chips' corner radius, against their height (the kit's 0.15 cm on a 0.35 cm chip).
    public static let chipCorner: Float = 0.43

    /// Where a chip's middle sits above the board: a seventh of its height over the cookie's top, so it stands
    /// about two thirds proud of it (the kit's 0.95 cm on a 0.9 cm cookie).
    public static func chipCentre(_ chip: Chip) -> Float { thickness + chip.size.y / 7 }
}
