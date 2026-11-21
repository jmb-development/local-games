import XCTest
import RealtimeKit
import AppUI
@testable import Baseball

/// The proof that moving Spoon Ball's toy person into the shared `ToyFigure` (RealtimeKit), `ToyFigurePalette` and
/// `ToyFigureLook` (AppUI) changed nothing Spoon Ball draws: every team's figure, built through the shared API
/// (`SpoonBallOutfit.outfit(team:glove:)` into `ToyFigure.models`, and `SpoonBallOutfit.palette(team:)`), has
/// exactly the meshes and the palette recorded from the Baseball-only figure before the move (main at f1a8157).
final class BaseballFigureUnchangedTests: XCTestCase {
    typealias Fig = SpoonBallFigure

    /// Recorded before the move, for each look (band, glove hand) and model in order: name, joint, casts a shadow,
    /// when it shows, vertices, triangles, its parts' swatches, and weighted sums of its positions, normals,
    /// texture coordinates and indices (any moved, turned, recoloured or re-cut vertex changes them).
    private let recorded: [(band: Bool, glove: String, name: String, joint: String, shadow: Bool, showing: String,
                            vertices: Int, triangles: Int, swatches: String, positions: Double, normals: Double,
                            uvs: Double, indices: Double)] = [
        (false, "left", "chestModel", "chest", true, "always", 384, 588, "paint", 2456.699, -3.856, 408.0000, 676053),
        (false, "left", "headModel", "head", true, "always", 768, 1116, "skin,rubber,rubber,paint,deep", 8534.698, 24.590, 934.5000, 2551749),
        (false, "left", "sleeveLeft", "upperLeft", false, "always", 216, 300, "paint", -891.543, -3.045, 229.5000, 193725),
        (false, "left", "bareForearm", "foreLeft", false, "bare", 216, 300, "skin", -976.503, -3.045, 283.5000, 193725),
        (false, "left", "mitt", "foreLeft", false, "mitt", 422, 532, "skin,linen,linen,cuff", -2351.168, 42.197, 639.8750, 626337),
        (false, "left", "sleeveRight", "upperRight", false, "always", 216, 300, "paint", -891.543, -3.045, 229.5000, 193725),
        (false, "left", "forearmRight", "foreRight", false, "always", 216, 300, "skin", -976.503, -3.045, 283.5000, 193725),
        (false, "left", "thighLeft", "thighLeft", false, "always", 216, 300, "deep", -807.303, -3.045, 256.5000, 193725),
        (false, "left", "shinLeft", "shinLeft", false, "always", 432, 600, "deep,rubber", -2253.225, -3.090, 567.0000, 776250),
        (false, "left", "thighRight", "thighRight", false, "always", 216, 300, "deep", -807.303, -3.045, 256.5000, 193725),
        (false, "left", "shinRight", "shinRight", false, "always", 432, 600, "deep,rubber", -2253.225, -3.090, 567.0000, 776250),
        (false, "right", "chestModel", "chest", true, "always", 384, 588, "paint", 2456.699, -3.856, 408.0000, 676053),
        (false, "right", "headModel", "head", true, "always", 768, 1116, "skin,rubber,rubber,paint,deep", 8534.698, 24.590, 934.5000, 2551749),
        (false, "right", "sleeveLeft", "upperLeft", false, "always", 216, 300, "paint", -891.543, -3.045, 229.5000, 193725),
        (false, "right", "forearmLeft", "foreLeft", false, "always", 216, 300, "skin", -976.503, -3.045, 283.5000, 193725),
        (false, "right", "sleeveRight", "upperRight", false, "always", 216, 300, "paint", -891.543, -3.045, 229.5000, 193725),
        (false, "right", "bareForearm", "foreRight", false, "bare", 216, 300, "skin", -976.503, -3.045, 283.5000, 193725),
        (false, "right", "mitt", "foreRight", false, "mitt", 422, 532, "skin,linen,linen,cuff", -2938.568, 42.197, 639.8750, 626337),
        (false, "right", "thighLeft", "thighLeft", false, "always", 216, 300, "deep", -807.303, -3.045, 256.5000, 193725),
        (false, "right", "shinLeft", "shinLeft", false, "always", 432, 600, "deep,rubber", -2253.225, -3.090, 567.0000, 776250),
        (false, "right", "thighRight", "thighRight", false, "always", 216, 300, "deep", -807.303, -3.045, 256.5000, 193725),
        (false, "right", "shinRight", "shinRight", false, "always", 432, 600, "deep,rubber", -2253.225, -3.090, 567.0000, 776250),
        (true, "left", "chestModel", "chest", true, "always", 600, 888, "paint,cream", 4048.534, 0.162, 745.5000, 1560978),
        (true, "left", "headModel", "head", true, "always", 768, 1116, "skin,rubber,rubber,paint,deep", 8534.698, 24.590, 934.5000, 2551749),
        (true, "left", "sleeveLeft", "upperLeft", false, "always", 216, 300, "paint", -891.543, -3.045, 229.5000, 193725),
        (true, "left", "bareForearm", "foreLeft", false, "bare", 216, 300, "skin", -976.503, -3.045, 283.5000, 193725),
        (true, "left", "mitt", "foreLeft", false, "mitt", 422, 532, "skin,linen,linen,cuff", -2351.168, 42.197, 639.8750, 626337),
        (true, "left", "sleeveRight", "upperRight", false, "always", 216, 300, "paint", -891.543, -3.045, 229.5000, 193725),
        (true, "left", "forearmRight", "foreRight", false, "always", 216, 300, "skin", -976.503, -3.045, 283.5000, 193725),
        (true, "left", "thighLeft", "thighLeft", false, "always", 216, 300, "deep", -807.303, -3.045, 256.5000, 193725),
        (true, "left", "shinLeft", "shinLeft", false, "always", 432, 600, "deep,rubber", -2253.225, -3.090, 567.0000, 776250),
        (true, "left", "thighRight", "thighRight", false, "always", 216, 300, "deep", -807.303, -3.045, 256.5000, 193725),
        (true, "left", "shinRight", "shinRight", false, "always", 432, 600, "deep,rubber", -2253.225, -3.090, 567.0000, 776250),
        (true, "right", "chestModel", "chest", true, "always", 600, 888, "paint,cream", 4048.534, 0.162, 745.5000, 1560978),
        (true, "right", "headModel", "head", true, "always", 768, 1116, "skin,rubber,rubber,paint,deep", 8534.698, 24.590, 934.5000, 2551749),
        (true, "right", "sleeveLeft", "upperLeft", false, "always", 216, 300, "paint", -891.543, -3.045, 229.5000, 193725),
        (true, "right", "forearmLeft", "foreLeft", false, "always", 216, 300, "skin", -976.503, -3.045, 283.5000, 193725),
        (true, "right", "sleeveRight", "upperRight", false, "always", 216, 300, "paint", -891.543, -3.045, 229.5000, 193725),
        (true, "right", "bareForearm", "foreRight", false, "bare", 216, 300, "skin", -976.503, -3.045, 283.5000, 193725),
        (true, "right", "mitt", "foreRight", false, "mitt", 422, 532, "skin,linen,linen,cuff", -2938.568, 42.197, 639.8750, 626337),
        (true, "right", "thighLeft", "thighLeft", false, "always", 216, 300, "deep", -807.303, -3.045, 256.5000, 193725),
        (true, "right", "shinLeft", "shinLeft", false, "always", 432, 600, "deep,rubber", -2253.225, -3.090, 567.0000, 776250),
        (true, "right", "thighRight", "thighRight", false, "always", 216, 300, "deep", -807.303, -3.045, 256.5000, 193725),
        (true, "right", "shinRight", "shinRight", false, "always", 432, 600, "deep,rubber", -2253.225, -3.090, 567.0000, 776250),
    ]

    /// The palette texture's cells before the move, left to right (paint, deep, skin, rubber, cream, linen, cuff,
    /// and the spare cell in the team colour), with their roughness and clearcoat.
    private let colours: [[UInt32]] = [
        [0xDB3B36, 0xC0352F, 0xF5D9B8, 0x2C2623, 0xF7F0E4, 0xF4ECDD, 0xA8C6E4, 0xDB3B36],
        [0x7BCB6E, 0x4E9A43, 0xF5D9B8, 0x2C2623, 0xF7F0E4, 0xF4ECDD, 0xA8C6E4, 0x7BCB6E],
    ]
    private let roughness: [Float] = [0.5, 0.6, 0.5, 0.75, 0.5, 0.95, 0.85, 0.5]
    private let clearcoat: [Float] = [0.6, 0.4, 0.6, 0, 0.6, 0, 0, 0.6]

    func testASpoonBallFigureThroughTheSharedFigureIsUnchanged() {
        var built: [(Bool, String, Fig.Model)] = []
        for (team, glove) in [(0, Fig.Side.left), (0, .right), (1, .left), (1, .right)] {
            let outfit = SpoonBallOutfit.outfit(team: team, glove: glove)
            XCTAssertEqual(outfit, Fig.Outfit(cap: true, band: team == 1, mitt: glove))
            XCTAssertEqual(Fig.models(outfit), SpoonBallOutfit.models(band: team == 1, glove: glove))
            for model in Fig.models(outfit) { built.append((team == 1, "\(glove)", model)) }
        }
        XCTAssertEqual(built.count, recorded.count)
        for ((band, glove, model), r) in zip(built, recorded) {
            let label = "\(r.band) \(r.glove) \(r.name)"
            XCTAssertEqual(band, r.band, label)
            XCTAssertEqual(glove, r.glove, label)
            XCTAssertEqual(model.name, r.name, label)
            XCTAssertEqual(model.joint, r.joint, label)
            XCTAssertEqual(model.castsShadow, r.shadow, label)
            XCTAssertEqual("\(model.showing)", r.showing, label)
            XCTAssertEqual(model.parts.map { "\($0.swatch)" }.joined(separator: ","), r.swatches, label)
            let m = Fig.mesh(model)
            XCTAssertEqual(m.positions.count, r.vertices, label)
            XCTAssertEqual(m.triangles, r.triangles, label)
            let sums = Self.sums(m)
            XCTAssertEqual(sums.positions, r.positions, accuracy: 0.01, label)
            XCTAssertEqual(sums.normals, r.normals, accuracy: 0.01, label)
            XCTAssertEqual(sums.uvs, r.uvs, accuracy: 0.001, label)
            XCTAssertEqual(sums.indices, r.indices, label)
        }

        for team in 0...1 {
            let palette = SpoonBallOutfit.palette(team: team)
            XCTAssertEqual(palette.key, "spoonball-figure-\(team)", "the same texture and material cache keys")
            XCTAssertEqual(palette.colours.map(\.rgb), colours[team], "team \(team)")
            XCTAssertEqual(palette.paint, TeamColor.spoonBall[team].bright)
            XCTAssertEqual(palette.deep, TeamColor.spoonBall[team].deep)
        }
        XCTAssertEqual(ToyFigurePalette.roughnessCells, roughness)
        XCTAssertEqual(ToyFigurePalette.clearcoatCells, clearcoat)
        XCTAssertEqual(ToyFigure.paletteCells, 8)
    }

    /// The weighted sums the recording was made with.
    private static func sums(_ m: Fig.Mesh) -> (positions: Double, normals: Double, uvs: Double, indices: Double) {
        var ps: Double = 0, ns: Double = 0, us: Double = 0, ws: Double = 0
        for (i, p) in m.positions.enumerated() {
            let w = Double(i % 7 + 1)
            ps += Double(p.x) * w + Double(p.y) * 2 * w + Double(p.z) * 3 * w
        }
        for (i, n) in m.normals.enumerated() {
            let w = Double(i % 5 + 1)
            ns += Double(n.x) * w + Double(n.y) * 2 * w + Double(n.z) * 3 * w
        }
        for uv in m.uvs { us += Double(uv.x) + Double(uv.y) * 2 }
        for (i, idx) in m.indices.enumerated() { ws += Double(idx) * Double(i % 3 + 1) }
        return (ps, ns, us, ws)
    }
}
