#if os(iOS)
import RealityKit
import simd
import AppUI

/// What stands on a map's spaces: real things from the kitchen, not tiles with a symbol. Everything here is added to a
/// `KitchenBatch`, so a whole board of them draws in one call per material.
@MainActor
enum SpacePieces {
    typealias Place = KitchenGeometry.Place

    /// How far a space's piece reaches from its middle (scene cm).
    nonisolated static let radius: Float = 3.8

    /// Colours the kitchen palette has no name for.
    enum Paint {
        static let bag = HexColor(0x3F9AA0)
        static let trick = HexColor(0x2F62C4)
        static let fire = HexColor(0xE0702A)
        static let fortune = HexColor(0xC0352F)
        static let duel = HexColor(0x4A4440)
        static let paperBag = HexColor(0xC99A62)
        static let jam = HexColor(0xB3202C)
        static let drop = HexColor(0xCFEAF6)
    }

    /// The top of a space's piece above what it stands on: where feet go.
    static func height(_ kind: BoardMap.Kind) -> Float {
        switch kind {
        case .start: return 0.9
        case .crumbs: return 1.15
        case .spill: return 1.25
        case .bag, .duel, .trick, .fortune: return 1.15
        }
    }

    /// Where a player stands on a space: beside a coaster's centrepiece, in the middle of the rest.
    static func footing(_ kind: BoardMap.Kind) -> SIMD3<Float> {
        switch kind {
        case .bag, .duel, .fortune: return [0, height(kind), 2.2]
        default: return [0, height(kind), 0]
        }
    }

    static func add(_ kind: BoardMap.Kind, at p: SIMD3<Float>, seed: Int, trick: BoardMap.Trick, to batch: inout KitchenBatch) {
        let turn = Float(seed) * 1.7
        switch kind {
        case .start: napkin(at: p, to: &batch)
        case .crumbs: cookie(at: p, turn: turn, to: &batch)
        case .spill: saucer(at: p, turn: turn, to: &batch)
        case .bag:
            coaster(Paint.bag, at: p, to: &batch)
            lunchBag(at: p + [0, 1.1, -0.9], turn: 0.3 + sin(turn) * 0.25, to: &batch)
        case .duel:
            coaster(Paint.duel, at: p, to: &batch)
            shaker(KitchenPalette.chalk, at: p + [-1.45, 1.1, -1], to: &batch)
            shaker(KitchenPalette.rubber, at: p + [1.45, 1.1, -1], to: &batch)
        case .trick:
            switch trick {
            case .wash, .sweep:
                coaster(Paint.trick, at: p, to: &batch)
                drop(at: p + [0, 1.15, 0], to: &batch)
            case .fling:
                coaster(Paint.fire, at: p, to: &batch)
                flame(at: p + [0, 1.15, 0], to: &batch)
            }
        case .fortune:
            coaster(Paint.fortune, at: p, to: &batch)
            fortuneCookie(at: p + [0, 1.1, -1], turn: sin(turn) * 0.5, to: &batch)
        }
    }

    /// The dotted line between two spaces.
    static func dots(from a: SIMD3<Float>, to b: SIMD3<Float>, to batch: inout KitchenBatch) {
        let flat = SIMD3<Float>(b.x - a.x, 0, b.z - a.z), length = simd_length(flat)
        let gap = radius + 0.7
        guard length > gap * 2 else { return }
        let count = max(1, Int((length - gap * 2) / 1.9))
        for k in 0...count {
            let along = gap + (length - gap * 2) * Float(k) / Float(count)
            // The line lies on whichever of the two surfaces is under it: the first half on one, the rest on the other.
            let y = along < length / 2 ? a.y : b.y
            let at = SIMD3<Float>(a.x, y + 0.1, a.z) + flat / length * along
            batch.add("dots", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
                $0.cylinder(radius: 0.5, height: 0.18, segments: 12, place: Place(at: at))
            }
        }
    }

    // MARK: Pieces

    static func cookie(at p: SIMD3<Float>, turn: Float, radius r: Float = radius, to batch: inout KitchenBatch) {
        batch.add("cookie", KitchenMaterial.matteFood(KitchenPalette.cookie)) {
            $0.lathe([[0, 0], [r * 0.93, 0], [r, 0.3], [r * 0.98, 0.7], [r * 0.86, 1.0], [r * 0.5, 1.12], [0, 1.15]],
                     segments: 28, place: Place(at: p))
        }
        batch.add("chips", KitchenMaterial.glazedFood(KitchenPalette.chocolate)) {
            for k in 0..<7 {
                let a = turn + Float(k) * 2.4, d = r * (0.18 + 0.1 * Float(k))
                $0.sphere(radius: 0.52, segments: 10, rings: 6,
                          place: Place(at: p + [cos(a) * d, 1.05 - 0.02 * Float(k), sin(a) * d], scale: [1, 0.6, 1]))
            }
        }
    }

    static func saucer(at p: SIMD3<Float>, turn: Float, to batch: inout KitchenBatch) {
        let r = radius
        batch.add("saucer", KitchenMaterial.ceramic()) {
            $0.lathe([[0, 0.05], [r * 0.6, 0.05], [r * 0.95, 0.85], [r * 1.05, 1.1], [r * 1.0, 1.2], [r * 0.66, 0.6], [0, 0.55]],
                     segments: 30, place: Place(at: p))
        }
        batch.add("jam", KitchenMaterial.glazedFood(Paint.jam)) {
            let spin = simd_quatf(angle: turn, axis: [0, 1, 0])
            $0.sphere(radius: 2.4, segments: 20, rings: 10, place: Place(at: p + [0, 0.75, 0], turn: spin, scale: [1.1, 0.24, 0.92]))
            for (a, d, s) in [(Float(0.4), Float(2.3), Float(1.0)), (2.6, 2.2, 0.8), (4.4, 2.35, 0.65)] {
                $0.sphere(radius: s, segments: 14, rings: 8,
                          place: Place(at: p + [cos(a + turn) * d, 0.8, sin(a + turn) * d], scale: [1.1, 0.4, 1]))
            }
        }
    }

    static func coaster(_ colour: HexColor, at p: SIMD3<Float>, to batch: inout KitchenBatch) {
        let r = radius
        batch.add("coaster-\(colour.rgb)", KitchenMaterial.toyPaint(colour)) {
            $0.lathe([[0, 0], [r - 0.3, 0], [r, 0.3], [r, 0.8], [r - 0.3, 1.1], [0, 1.1]], segments: 32, place: Place(at: p))
        }
        batch.add("coasterRing", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            $0.torus(major: r * 0.8, minor: 0.17, segments: 32, sides: 6,
                     place: Place(at: p + [0, 1.08, 0], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
        }
    }

    static func lunchBag(at p: SIMD3<Float>, turn: Float, to batch: inout KitchenBatch) {
        let spin = simd_quatf(angle: turn, axis: [0, 1, 0])
        func place(_ local: SIMD3<Float>) -> Place { Place(at: p + spin.act(local), turn: spin) }
        batch.add("paperBag", KitchenMaterial.matteFood(Paint.paperBag)) {
            $0.box([4.1, 4.6, 2.7], corner: 0.22, place: place([0, 2.3, 0]))
        }
        batch.add("paperFold", KitchenMaterial.matteFood(Paint.paperBag.mixed(with: KitchenPalette.chocolate, amount: 0.22))) {
            $0.box([4.3, 0.55, 2.9], corner: 0.18, place: place([0, 4.65, 0]))
            $0.box([0.08, 4.0, 1.5], place: place([2.06, 2.2, 0]))
        }
        batch.add("tomato", KitchenMaterial.glazedFood(KitchenPalette.tomato)) {
            $0.sphere(radius: 1.15, segments: 18, rings: 10, place: place([-0.7, 5.3, 0.1]))
        }
        batch.add("greens", KitchenMaterial.glazedFood(KitchenPalette.leaf)) {
            $0.sphere(radius: 0.8, segments: 14, rings: 8, place: place([1.05, 5.2, -0.1]))
            for k in 0..<5 {
                let a = Float(k) * 1.257
                $0.box([0.9, 0.12, 0.3], corner: 0.05,
                       place: Place(at: p + spin.act([-0.7 + cos(a) * 0.42, 6.38, 0.1 + sin(a) * 0.42]),
                                    turn: spin * simd_quatf(angle: -a, axis: [0, 1, 0])))
            }
        }
    }

    static func shaker(_ colour: HexColor, at p: SIMD3<Float>, to batch: inout KitchenBatch) {
        batch.add("shaker-\(colour.rgb)", KitchenMaterial.ceramic(tint: colour)) {
            $0.lathe([[0, 0], [1.05, 0], [1.2, 0.25], [1.1, 1.4], [0.85, 2.9], [0, 2.9]], segments: 20, place: Place(at: p))
        }
        batch.add("steel", KitchenMaterial.steel) {
            $0.lathe([[0.86, 2.85], [0.95, 2.95], [0.95, 3.4], [0.6, 3.95], [0, 4.1]], segments: 20, place: Place(at: p))
        }
    }

    /// A flat flame, tip to the back: this space sets the coals going.
    static func flame(at p: SIMD3<Float>, to batch: inout KitchenBatch) {
        let outline: [SIMD2<Float>] = [[0, -2.7], [0.9, -1.5], [1.35, -0.9], [1.75, 0.2], [1.5, 1.3], [0.7, 2], [-0.7, 2], [-1.5, 1.3], [-1.75, 0.2],
                                       [-1.45, -0.8], [-1.0, -1.35], [-0.55, -0.9]]
        batch.add("flameOuter", KitchenMaterial.toyPaint(HexColor(0xFFD24A))) { $0.plate(outline, height: 0.35, place: Place(at: p)) }
        batch.add("flameInner", KitchenMaterial.toyPaint(HexColor(0xFFF3C4))) {
            $0.plate(outline.map { [$0.x * 0.5, $0.y * 0.5 + 0.8] }, height: 0.5, place: Place(at: p))
        }
    }

    static func drop(at p: SIMD3<Float>, to batch: inout KitchenBatch) {
        // A water drop lying flat, its point away from the camera.
        var outline: [SIMD2<Float>] = [[0, -2.1]]
        for k in 0...10 {
            let a = -0.62 + Float(k) / 10 * (.pi + 1.24)
            outline.append([cos(a) * 1.35, 0.55 + sin(a) * 1.35])
        }
        batch.add("drop", KitchenMaterial.glazedFood(Paint.drop)) { $0.plate(outline, height: 0.3, place: Place(at: p)) }
    }

    static func fortuneCookie(at p: SIMD3<Float>, turn: Float, to batch: inout KitchenBatch) {
        let spin = simd_quatf(angle: turn, axis: [0, 1, 0])
        batch.add("fortune", KitchenMaterial.ceramic(tint: KitchenPalette.crust.mixed(with: KitchenPalette.butter, amount: 0.35))) {
            // Two folded halves meeting at a crease.
            for side in [Float(-1), 1] {
                $0.sphere(radius: 1.25, segments: 18, rings: 12,
                          place: Place(at: p + spin.act([side * 1.0, 1.25, 0.25]),
                                       turn: spin * simd_quatf(angle: side * -0.75, axis: [0, 0, 1]), scale: [1.35, 0.95, 0.85]))
            }
        }
        batch.add("slip", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            $0.box([2.9, 0.1, 0.8], place: Place(at: p + spin.act([0.5, 0.12, 2.3]), turn: spin * simd_quatf(angle: 0.2, axis: [0, 1, 0])))
        }
    }

    static func napkin(at p: SIMD3<Float>, to batch: inout KitchenBatch) {
        let turn = simd_quatf(angle: 0.5, axis: [0, 1, 0])
        let r = radius
        func square(_ size: Float, _ y: Float, _ h: Float) -> (inout KitchenGeometry) -> Void {
            { $0.box([size, h, size], corner: h * 0.4, place: Place(at: p + [0, y, 0], turn: turn)) }
        }
        batch.add("napkin", KitchenMaterial.matteFood(KitchenPalette.chalk), square(r * 2.6, 0.4, 0.8))
        batch.add("napkinRed", KitchenMaterial.matteFood(KitchenPalette.tomato), square(r * 1.85, 0.82, 0.08))
        batch.add("napkinTop", KitchenMaterial.matteFood(KitchenPalette.chalk), square(r * 1.6, 0.87, 0.08))
    }
}
#endif
