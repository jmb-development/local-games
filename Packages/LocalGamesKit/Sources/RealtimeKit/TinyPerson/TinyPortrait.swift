import Foundation
import GameCore
#if canImport(simd)
import simd
#endif

/// A tiny person's picture, drawn here triangle by triangle with no graphics library, so the face beside a player's name is
/// always the face of the person who plays, and a test on Linux sees the very picture the phone shows: `picture` is the head
/// and shoulders from in front (the round portraits), `sprites` the whole person from the side (Splat Pack).
public enum TinyPortrait {
    typealias P = SIMD3<Float>

    /// A picture with nothing behind the person: four bytes a pixel (red, green, blue and how solid, already multiplied by
    /// it), top row first.
    public struct Picture: Sendable {
        public let width: Int
        public let height: Int
        public var rgba: [UInt8]

        /// The same shape in plain white.
        public var white: Picture {
            var p = self
            for i in stride(from: 0, to: rgba.count, by: 4) {
                for k in 0..<3 { p.rgba[i + k] = rgba[i + 3] }
            }
            return p
        }
    }

    /// Who is in the picture: everything of a look that shows in one, so two looks with the same key share a picture.
    public static func key(_ look: AvatarLook) -> String {
        "\(TinyPerson.Person(look).key)-s\(look.skin)-y\(look.eyes)-m\(look.mouth)-b\(look.brows)-c\(look.hairColor)-t\(look.shirt)-w\(look.undershirt)"
    }

    // MARK: Head and shoulders

    /// How the picture is framed (the figure's units): the middle of it and half its side.
    static let middle: Float = 4.02, half: Float = 1.97

    /// `look` in `colours`, `size` pixels a side.
    public static func picture(_ look: AvatarLook, _ colours: TinyPaint.Colours, size: Int) -> Picture {
        let person = TinyPerson.Person(look, isSeated: true)
        let detail: TinyPerson.Detail = size > 200 ? .close : .game
        let model = TinyPerson.model(person, detail)
        let paint = TinyPaint.bitmap(look, colours, light: model.faceLight, size: detail == .close ? 1024 : 512)
        var drive = ToyFigure.Drive()
        // Turned a little to the side, the way people sit for a picture.
        drive.look = 0.05
        // Seen from in front, a little to the figure's left and a little above.
        let turn = Quat(angle: 0.08, axis: [0, 0, 1]) * Quat(angle: 0.20, axis: [0, 1, 0])
        return draw(model.posed(TinyPerson.pose(drive)), paint, turn: turn, middle: [0, middle + person.lift, 0],
                    width: size, height: size, scale: Float(size) / (2 * half))
    }

    // MARK: The whole person from the side

    /// The frames of `sprites`, in order: standing, in the air, and one stride of a run.
    public enum Frame {
        public static let standing = 0, air = 1, firstStep = 2, steps = 8
        public static let count = firstStep + steps
        /// The frame `stride` radians into a run.
        public static func step(_ stride: Double) -> Int {
            let turns = stride / (2 * .pi)
            return firstStep + min(Int((turns - turns.rounded(.down)) * Double(steps)), steps - 1)
        }
    }
    /// What a sprite shows, in the figure's units: from its feet up, and either side of them.
    public static let spriteHalfWidth: Float = 2.2, spriteTop: Float = 6.4, spriteFoot: Float = 0.42
    /// Where the arm that is left out joins the body in a sprite: across and up from the feet.
    public static var spriteShoulder: SIMD2<Float> {
        [-TinyPerson.shoulderHalf * cos(sideways), TinyPerson.hipY + TinyPerson.shoulderUp]
    }
    /// How far the figure is turned from facing the viewer, toward the viewer's right.
    static let sideways: Float = 0.9
    static let spriteTurn = Quat(angle: 0.10, axis: [0, 0, 1]) * Quat(angle: sideways, axis: [0, 1, 0])

    /// `look` in `colours` going to the viewer's right, `scale` pixels to the figure's unit, one picture for each `Frame`.
    /// The near arm is left out: the game draws it itself, wherever it points. The frames are drawn on every core at once,
    /// so call it off the main thread.
    public static func sprites(_ look: AvatarLook, _ colours: TinyPaint.Colours, mark: Int?, scale: Float) -> [Picture] {
        let model = TinyPerson.model(.init(look, mark: mark), .game)
        let paint = TinyPaint.bitmap(look, colours, light: model.faceLight, size: 512)
        let near = [TinyPerson.Bone.upperRight, .foreRight].map { UInt8($0.rawValue) }
        func sprite(_ frame: Int) -> Picture {
            var drive = ToyFigure.Drive()
            // The face a little toward the viewer.
            drive.look = -0.35
            switch frame {
            case Frame.standing: break
            case Frame.air:
                drive.run = 0.7
                drive.stride = 1.9
                drive.glove = [0.5, 4.2, -1.9]
            default:
                drive.run = 1
                drive.stride = Float(frame - Frame.firstStep) / Float(Frame.steps) * 2 * .pi
            }
            var mesh = model.posed(TinyPerson.pose(game: drive))
            mesh.indices = stride(from: 0, to: mesh.indices.count, by: 3).flatMap { t -> [UInt32] in
                let i = Int(mesh.indices[t])
                return i < model.body.bones.count && near.contains(model.body.bones[i].x) ? [] : Array(mesh.indices[t..<(t + 3)])
            }
            let high = (spriteTop + spriteFoot)
            return draw(mesh, paint, turn: spriteTurn, middle: [0, high / 2 - spriteFoot, 0], width: Int(spriteHalfWidth * 2 * scale),
                        height: Int(high * scale), scale: scale)
        }
        var pictures = [Picture?](repeating: nil, count: Frame.count)
        pictures.withUnsafeMutableBufferPointer { made in
            // Each turn writes its own place.
            nonisolated(unsafe) let made = made
            DispatchQueue.concurrentPerform(iterations: Frame.count) { made[$0] = sprite($0) }
        }
        return pictures.compactMap { $0 }
    }

    // MARK: At the wheel

    /// What `driver` shows, in the figure's units: up from the hips, down to the seat, and either side of them.
    public static let driverHalfWidth: Float = 2.2, driverTop: Float = 5, driverSeat: Float = 0.6

    /// `look` in `colours` sitting at a wheel and going to the viewer's right, from the side, `scale` pixels to the figure's
    /// unit. `hands` is where both hands meet the wheel, ahead of the hips and up from them; nil leaves them hanging.
    public static func driver(_ look: AvatarLook, _ colours: TinyPaint.Colours, mark: Int?, hands: SIMD2<Float>?,
                              scale: Float) -> Picture {
        let model = TinyPerson.model(.init(look, mark: mark, isSeated: true), .game)
        let paint = TinyPaint.bitmap(look, colours, light: model.faceLight, size: 512)
        var drive = ToyFigure.Drive()
        drive.look = -0.35
        if let hands {
            drive.glove = [hands.x, TinyPerson.hipY + hands.y, -0.5]
            drive.hand = [hands.x, TinyPerson.hipY + hands.y, 0.5]
            drive.touch = [1, 1]
        }
        let high = driverTop + driverSeat
        return draw(model.posed(TinyPerson.pose(game: drive)), paint, turn: Quat(angle: 1.2, axis: [0, 1, 0]),
                    middle: [0, TinyPerson.hipY + high / 2 - driverSeat, 0], width: Int(driverHalfWidth * 2 * scale),
                    height: Int(high * scale), scale: scale)
    }

    // MARK: Drawing

    /// `mesh` painted with `paint`, turned by `turn` about `middle`, which is the middle of the picture, `scale` pixels to the
    /// figure's unit.
    static func draw(_ mesh: TinyMesh, _ paint: TinyPaint.Bitmap, turn: Quat, middle: P, width: Int, height: Int,
                     scale: Float) -> Picture {
        let w = width * 2, h = height * 2, scale = scale * 2, away: Float = 13
        var at: [P] = [], normals: [P] = []
        at.reserveCapacity(mesh.positions.count)
        normals.reserveCapacity(mesh.positions.count)
        for (p, normal) in zip(mesh.positions, mesh.normals) {
            let q = turn.act(p - middle), near = away / (away - q.x)
            at.append(P(Float(w) / 2 - q.z * near * scale, Float(h) / 2 - q.y * near * scale, q.x))
            normals.append(turn.act(normal))
        }

        var depth = [Float](repeating: -.infinity, count: w * h)
        var pixels = [SIMD3<Float>](repeating: .zero, count: w * h)
        let texture = Float(paint.size)
        func colour(_ uv: SIMD2<Float>) -> P {
            // Smoothed between the four texels round it.
            let q = simd_clamp(SIMD2(uv.x, 1 - uv.y) * texture - 0.5, .zero, SIMD2(repeating: texture - 1.001))
            let x = Int(q.x), y = Int(q.y), f = q - SIMD2(Float(x), Float(y))
            func texel(_ i: Int, _ j: Int) -> P {
                let k = (j * paint.size + i) * 4
                return P(Float(paint.rgba[k]), Float(paint.rgba[k + 1]), Float(paint.rgba[k + 2])) / 255
            }
            let top = texel(x, y) * (1 - f.x) + texel(x + 1, y) * f.x
            let bottom = texel(x, y + 1) * (1 - f.x) + texel(x + 1, y + 1) * f.x
            return top * (1 - f.y) + bottom * f.y
        }
        let key = simd_normalize(P(0.62, 0.66, 0.42)), glint = simd_normalize(key + P(1, 0, 0))
        for t in stride(from: 0, to: mesh.indices.count, by: 3) {
            let ia = Int(mesh.indices[t]), ib = Int(mesh.indices[t + 1]), ic = Int(mesh.indices[t + 2])
            let a = at[ia], b = at[ib], c = at[ic]
            let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            guard abs(area) > 1e-6 else { continue }
            let x0 = max(Int(min(a.x, b.x, c.x)), 0), x1 = min(Int(max(a.x, b.x, c.x)) + 1, w - 1)
            let y0 = max(Int(min(a.y, b.y, c.y)), 0), y1 = min(Int(max(a.y, b.y, c.y)) + 1, h - 1)
            guard x0 <= x1, y0 <= y1 else { continue }
            for y in y0...y1 {
                for x in x0...x1 {
                    let px = Float(x) + 0.5, py = Float(y) + 0.5
                    let wb = ((px - a.x) * (c.y - a.y) - (py - a.y) * (c.x - a.x)) / area
                    let wc = ((b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x)) / area
                    let wa = 1 - wb - wc
                    guard wa >= 0, wb >= 0, wc >= 0 else { continue }
                    let z = a.z * wa + b.z * wb + c.z * wc
                    guard z > depth[y * w + x] else { continue }
                    depth[y * w + x] = z
                    let normal = simd_normalize(normals[ia] * wa + normals[ib] * wb + normals[ic] * wc)
                    let paint = colour(mesh.uvs[ia] * wa + mesh.uvs[ib] * wb + mesh.uvs[ic] * wc)
                    // A warm key light over the viewer's left shoulder, soft light from the sky, and an edge that catches it.
                    let sun = max(simd_dot(normal, key) * 0.75 + 0.25, 0), sky = 0.5 + 0.5 * normal.y
                    let edge = pow(max(1 - max(normal.x, 0), 0), 3), shine = pow(max(simd_dot(normal, glint), 0), 26)
                    let light = P(0.64, 0.635, 0.65) + P(0.13, 0.135, 0.15) * sky + P(0.44, 0.425, 0.385) * sun
                    pixels[y * w + x] = paint * light + P(repeating: 0.10 * edge * (0.4 + sky) + 0.055 * shine)
                }
            }
        }

        // Four of those to a pixel.
        var out = Picture(width: width, height: height, rgba: [UInt8](repeating: 0, count: width * height * 4))
        for y in 0..<height {
            for x in 0..<width {
                var sum = P.zero, solid: Float = 0
                for (i, j) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                    let k = (y * 2 + j) * w + x * 2 + i
                    if depth[k] > -.infinity {
                        sum += simd_clamp(pixels[k], .zero, P(repeating: 1))
                        solid += 1
                    }
                }
                let c = sum / 4 * 255 + 0.5, k = (y * width + x) * 4
                out.rgba[k] = UInt8(c.x); out.rgba[k + 1] = UInt8(c.y); out.rgba[k + 2] = UInt8(c.z)
                out.rgba[k + 3] = UInt8(solid / 4 * 255 + 0.5)
            }
        }
        return out
    }
}
