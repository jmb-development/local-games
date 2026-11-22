import Foundation
import GameCore
#if canImport(simd)
import simd
#endif

/// The toy person as a particular person: a player's character (`AvatarLook`) on the shared figure, so the
/// player's own character is the one out there playing and a team is nine different people, not nine copies.
/// Platform-free, so what it draws is counted and checked on Linux (`ToyFigurePersonTests`); `ToyFigureLook`
/// (AppUI) builds it, with one small texture a figure (`Atlas`) for its colours and its painted face, drawn by the
/// same code as the 2D portrait (`AvatarPainter`).
///
/// What changes with the person, all of it cosmetic (no joint moves, so every pose, reach, grip and hitbox is the
/// plain figure's):
/// - the head's shape (the look's four heads), its skin, ears, and a painted face (eyes, brows, mouth, cheeks,
///   freckles, facial hair) on the front half of the head;
/// - the hair, as 3D pieces for each style, built to show under a team cap at the sides and back (curls, a bun,
///   long hair down the back), so a cap never hides who someone is;
/// - glasses and headphones (the look's extras), and, when no team cap is worn, the look's own cap or beanie, or a
///   crown;
/// - the build (torso and limbs thinner or broader) and the height (the head higher or lower over a longer or
///   shorter torso; the legs, the shoulders and every joint stay put).
///
/// Still ten meshes a figure in one material: the hair, the hat and the extras are parts of the head's mesh. The
/// headwear is its own slot (`Headwear`) and a held thing (the oven mitt) its own model, so later cosmetics can
/// swap a hat or a held item without touching the rest.
extension ToyFigure {
    // MARK: The person

    /// The parts of a look that shape the 3D figure (the colours and the face are painted, `Atlas`).
    public struct Person: Hashable, Sendable {
        public var head: Int
        public var hair: Int
        public var extra: Int
        public var build: Int
        public var height: Int

        public init(head: Int = 0, hair: Int = 0, extra: Int = 0, build: Int = 0, height: Int = 0) {
            self.head = head
            self.hair = hair
            self.extra = extra
            self.build = build
            self.height = height
        }

        public init(_ look: AvatarLook) {
            self.init(head: look.head, hair: look.hair, extra: look.extra, build: look.build, height: look.height)
        }

        /// Names the person's meshes in the caches.
        public var key: String { "h\(head)-r\(hair)-x\(extra)-b\(build)-t\(height)" }

        /// The head's half-sizes (ahead, up, across) and how square it is (1 a plain ellipsoid; lower is squarer).
        /// Round, soft square, tall and wide, as in the 2D portrait, kept close to the plain head (0.95) so the
        /// cap fits every one, and never shallower in front than it (the face as far out under the brim).
        public var headHalf: SIMD3<Float> {
            switch head {
            case 1: return [0.95, 0.9, 0.96]
            case 2: return [0.86, 1.04, 0.88]
            case 3: return [0.95, 0.86, 1.05]
            default: return SIMD3(repeating: headRadius)
            }
        }
        public var headSquareness: Float { head == 1 ? 0.62 : 1 }

        /// The torso's scale (front to back, across) and the arms' and legs' radius scale: average, lean, stocky.
        public var torsoScale: SIMD2<Float> {
            switch build {
            case 1: return [0.9, 0.9]
            case 2: return [1.14, 1.16]
            default: return [1, 1]
            }
        }
        public var limbScale: Float {
            switch build {
            case 1: return 0.88
            case 2: return 1.12
            default: return 1
            }
        }

        /// How far the head sits above (or below) the plain figure's: middle, short, tall. The torso's top follows
        /// it most of the way and a neck fills the rest, so a tall person reads taller without a joint moving.
        public var lift: Float {
            switch height {
            case 1: return -0.22
            case 2: return 0.26
            default: return 0
            }
        }
        public static let torsoFollowsLift: Float = 0.6

        /// How far the cap sits above the plain figure's, so it rests on this head: raised over a taller head,
        /// never lowered (a flatter head sits inside the plain crown, which keeps the brim clear of the eyes).
        public var capLift: Float { lift + max(0, headHalf.y - headRadius) }

        /// The top of the figure standing (the cap's top with a team cap, otherwise the head's, hair aside).
        public func top(cap: Bool) -> Float {
            cap ? ToyFigure.height + capLift : hipY + neckUp + headUp + lift + headHalf.y
        }
    }

    /// What a figure wears on its head: the team cap, the look's own cap or beanie (no team cap), a crown, or
    /// nothing. Its own slot, so a later cosmetic (an earned hat) replaces it and nothing else.
    public enum Headwear: Sendable, Equatable {
        case teamCap, cap, beanie, crown, none

        /// What `person` wears in `outfit`: the team's cap over everything; otherwise the look's own hat style, or
        /// the crown extra.
        public static func of(_ person: Person, outfit: Outfit) -> Headwear {
            if outfit.cap { return .teamCap }
            switch person.hair {
            case 7: return .cap
            case 8: return .beanie
            default: return person.extra == 5 ? .crown : .none
            }
        }

        /// Whether it covers the top of the head (the hair then shows only below it).
        public var coversTop: Bool { self == .teamCap || self == .cap || self == .beanie }
    }

    /// How far hair stands out from the head, bare and under a hat (closer, so it hugs the head below the cap).
    public static let hairProud: Float = 0.07
    public static let hairProudUnderHat: Float = 0.04
    /// How low long hair reaches below a middle-height head's middle: to the top of the shoulders and no lower, so
    /// it clears them however the head turns.
    public static let longHairBottom: Float = -0.92

    // MARK: The texture (one a figure)

    /// The figure's one texture: on the left, a grid of colour cells (`Swatch`, four by four) that every plain part
    /// samples the middle of; on the right a square holding the painted face, the front half of the head seen
    /// straight on (`face`). In image terms: u across, v down from the top; twice as wide as it is tall. The face
    /// square's ground is the skin, so the face's edge meets the plain skin of the back of the head without a seam.
    public enum Atlas {
        public static let columns = 4
        public static let rows = 4

        /// The middle of `swatch`'s cell (image terms).
        public static func cell(_ swatch: Swatch) -> SIMD2<Float> {
            let col = swatch.rawValue % columns, row = swatch.rawValue / columns
            return [(Float(col) + 0.5) / Float(2 * columns), (Float(row) + 0.5) / Float(rows)]
        }

        /// The swatch whose cell holds `uv` (image terms; nil in the face square).
        public static func swatch(_ uv: SIMD2<Float>) -> Swatch? {
            guard uv.x >= 0, uv.x < 0.5, uv.y >= 0, uv.y < 1 else { return nil }
            let col = Int(uv.x * Float(2 * columns)), row = Int(uv.y * Float(rows))
            return Swatch(rawValue: row * columns + col)
        }

        /// The face square's middle and the radius (in the square's side) the head's outline fills.
        public static let faceCentre = SIMD2<Float>(0.75, 0.5)
        public static let faceRadius: Float = 0.46

        /// Where a direction from the head's middle (in the sphere the head is shaped from: +X ahead, +Y up, +Z
        /// the figure's right) lands in the face square, for the front half (x >= 0): seen from straight ahead, so
        /// the figure's right is on the image's left.
        public static func face(_ dir: SIMD3<Float>) -> SIMD2<Float> {
            faceCentre + SIMD2(-dir.z * faceRadius / 2, -dir.y * faceRadius)
        }

        /// Whether `uv` (image terms) is in the face square.
        public static func inFace(_ uv: SIMD2<Float>) -> Bool { uv.x >= 0.5 }
    }

    /// The painted face on the round head, in the head's sphere (z across to the figure's right, y up): the eyes'
    /// middles low on the face (below where the plain figure's dot eyes were, so the game's cameras see them under
    /// the brim) and their radius; the mouth's middle; the brows above the eyes. `face(head:)` moves them for
    /// the other heads.
    public static let paintedEye = SIMD2<Float>(0.38, -0.42)
    public static let paintedEyeRadius: Float = 0.21
    public static let paintedMouth: Float = -0.72
    public static let paintedBrow: Float = -0.16

    /// The painted face on `head` (one of the look's heads): the eyes, mouth and brows at the same height below the
    /// cap and the eyes the same distance apart as on the round head (a flatter head has them lower in its
    /// sphere, a wider one closer in it), so the brim clears the eyes on every head.
    public static func face(head: Int) -> (eye: SIMD2<Float>, mouth: Float, brow: Float) {
        let half = Person(head: head).headHalf
        let k = headRadius / half.y
        return ([paintedEye.x * headRadius / half.z, max(paintedEye.y * k, -0.6)], max(paintedMouth * k, -0.84),
                paintedBrow * k)
    }

    // MARK: Models

    /// The figure's models in `outfit` as `person`: the same ten joints, the same shadow casters and the same
    /// mitt swap as `models(_:)`, every part painted from the atlas (`mesh(_:atlas:)`).
    public static func models(_ outfit: Outfit, person: Person) -> [Model] {
        let ts = person.torsoScale, ls = person.limbScale
        func rod(_ name: String, _ swatch: Swatch, length: Float, radius: Float) -> Part {
            Part(name, .box(corner: radius * 0.96), swatch, at: [0, -length / 2, 0],
                 half: [radius, length / 2 + radius, radius], detail: 2)
        }
        // The torso: its top up with the head (most of the way), its depth and width with the build.
        let top = torsoTop + person.lift * Person.torsoFollowsLift
        let depth = torsoDepth * ts.x, width = torsoWidth * ts.y
        var chest = [Part("torso", .box(corner: 0.42), .paint, at: [0, (top + torsoBottom) / 2, 0],
                          half: [depth / 2, (top - torsoBottom) / 2, width / 2], detail: 3)]
        if outfit.band {
            chest.append(Part("band", .box(corner: bandCorner), .cream, at: [0, bandMiddle, 0],
                              half: [(depth + bandProud * 2) / 2, bandHeight / 2, (width + bandProud * 2) / 2],
                              detail: 2))
        }

        var all = [Model(name: "chestModel", joint: "chest", parts: chest, castsShadow: true, showing: .always),
                   Model(name: "headModel", joint: "head", parts: headParts(person, outfit: outfit, torsoTop: top),
                         castsShadow: true, showing: .always)]
        for (side, name) in [(Side.left, "Left"), (.right, "Right")] {
            all.append(Model(name: "sleeve\(name)", joint: "upper\(name)",
                             parts: [rod("sleeve", .paint, length: upperArm, radius: armRadius * ls)],
                             castsShadow: false, showing: .always))
            let forearm = rod("forearm", .skin, length: foreArm, radius: handRadius * ls)
            all.append(Model(name: side == outfit.mitt ? "bareForearm" : "forearm\(name)", joint: "fore\(name)",
                             parts: [forearm], castsShadow: false,
                             showing: side == outfit.mitt ? .bare : .always))
            if side == outfit.mitt {
                all.append(Model(name: "mitt", joint: "fore\(name)", parts: [forearm] + mittParts(side: side),
                                 castsShadow: false, showing: .mitt))
            }
        }
        for name in ["Left", "Right"] {
            all.append(Model(name: "thigh\(name)", joint: "thigh\(name)",
                             parts: [rod("thigh", .deep, length: thigh, radius: legRadius * ls)],
                             castsShadow: false, showing: .always))
            all.append(Model(name: "shin\(name)", joint: "shin\(name)",
                             parts: [rod("shin", .deep, length: shin, radius: legRadius * ls),
                                     Part("shoe", .box(corner: 0.15), .rubber, at: [shoeAhead, -shin - 0.12, 0],
                                          half: shoe / 2, detail: 2)],
                             castsShadow: false, showing: .always))
        }
        return all
    }

    /// The head's parts in the head joint's frame: the head (its painted front and plain back), ears and neck,
    /// then the hair, the headwear and the extras.
    static func headParts(_ person: Person, outfit: Outfit, torsoTop: Float) -> [Part] {
        let H = person.headHalf, sq = person.headSquareness
        let c = SIMD3<Float>(0, headUp + person.lift, 0)
        var parts: [Part] = [
            Part("face", .blob(square: sq, region: .front), .skin, at: c, half: H, detail: 24, painted: true),
            Part("scalp", .blob(square: sq, region: .back), .skin, at: c, half: H, detail: 24),
        ]
        // A neck down into the torso, so a tall person's raised head is joined on (hidden inside otherwise).
        let neckTop = c.y - H.y + 0.25, neckBottom = torsoTop - neckUp - 0.1
        if neckTop > neckBottom {
            parts.append(Part("neck", .cylinder, .skin, at: [0, (neckTop + neckBottom) / 2, 0],
                              half: [0.34, (neckTop - neckBottom) / 2, 0.34], detail: 12))
        }
        for s in [Float(-1), 1] {
            // Standing clear of any hair over the side of the head (the shell is `hairProud` out), so an ear is
            // either cleanly out of the hair or not there, never a patch poking through it.
            parts.append(Part("ear", .ball, .skin, at: c + [-0.06, -0.12, s * (H.z + 0.03)], half: [0.15, 0.22, 0.13],
                              detail: 8))
        }

        let wear = Headwear.of(person, outfit: outfit)
        parts += hairParts(person, under: wear, centre: c)
        parts += headwearParts(wear, person: person, centre: c)
        parts += extraParts(person, wear: wear, centre: c)
        return parts
    }

    /// A point on (or `out` beyond) a head of half-sizes `H` at elevation `up` and azimuth `round` (radians; 0
    /// ahead, pi/2 the figure's right), and the direction to it.
    private static func onHead(_ H: SIMD3<Float>, up: Float, round: Float, out: Float) -> (SIMD3<Float>, SIMD3<Float>) {
        let d = SIMD3<Float>(cos(up) * cos(round), sin(up), cos(up) * sin(round))
        return (d * (H + SIMD3(repeating: out)), d)
    }

    /// A turn taking +Y onto `d`.
    private static func pointing(_ d: SIMD3<Float>) -> Quat {
        let y = SIMD3<Float>(0, 1, 0), n = simd_normalize(d)
        let axis = simd_cross(y, n)
        let s = simd_length(axis)
        guard s > 1e-5 else { return n.y > 0 ? .identity : Quat(angle: .pi, axis: [1, 0, 0]) }
        return Quat(angle: atan2(s, simd_dot(y, n)), axis: axis / s)
    }

    private static func degrees(_ d: Float) -> Float { d * .pi / 180 }

    /// The hair for `person.hair`, shaped to show under `wear`: with the top covered, only what reaches out below
    /// a cap (the sides and back of the hair, curls round the sides, a bun out the back, long hair down it).
    static func hairParts(_ person: Person, under wear: Headwear, centre c: SIMD3<Float>) -> [Part] {
        let H = person.headHalf, sq = person.headSquareness
        let covered = wear.coversTop
        // Under a hat the hair sits closer to the head (only its lower band shows, so it reads as hair, not a
        // helmet), and only the band below the hat is kept, so it never pokes up through the crown of a cap on a
        // wide or square head.
        let proud = covered ? hairProudUnderHat : hairProud
        let shellHalf = H + SIMD3(repeating: proud)
        func region(front: Float, side: Float, back: Float) -> Region {
            covered ? .band(front: front, side: side, back: back, top: 0.3) : .hairline(front: front, side: side, back: back)
        }
        func shell(front: Float, side: Float, back: Float) -> Part {
            Part("hair", .blob(square: sq, region: region(front: front, side: side, back: back)), .hair, at: c,
                 half: shellHalf, detail: 20)
        }
        /// Soft rounded tufts along the shell's lower edge (and its fringe), so the edge is a run of locks rather
        /// than a cut line.
        func tufts(front: Float, side: Float, back: Float) -> [Part] {
            let r = region(front: front, side: side, back: back)
            var parts: [Part] = []
            let count = 14
            for k in 0..<count {
                let phi = 2 * Float.pi * (Float(k) + 0.5) / Float(count)
                let span = regionSpan(r, phi: phi)
                // Round the sides and back only: along the face they read as beads on the forehead or a lump on a
                // cheek (seen on a phone).
                guard span.bottom - span.top > 0.12, cos(phi) < 0.3 else { continue }
                // On the edge, mostly sunk into the shell and flattened against it: a soft scalloped edge.
                let theta = span.bottom - 0.03
                let d = SIMD3<Float>(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))
                parts.append(Part("tuft", .ball, .hair, at: c + d * (shellHalf - SIMD3(repeating: 0.03)),
                                  half: [0.17, 0.07, 0.17], turn: pointing(d), detail: 8))
            }
            return parts
        }
        let short = shell(front: 0.32, side: -0.08, back: -0.55)
        let shortTufts = tufts(front: 0.32, side: -0.08, back: -0.55)
        switch person.hair {
        case 1, 7, 8: // short (and what shows under the look's own cap or beanie)
            return [short] + shortTufts
        case 2: // curly: a close shell and puffs over it, round the sides and back under a cap
            var parts = [shell(front: 0.36, side: -0.02, back: -0.5)]
            var puffs: [(Float, Float)] = []
            if !covered {
                for k in 0..<5 { puffs.append((62, Float(k) * 72 + 36)) }
                puffs.append((88, 0))
            }
            for k in 0..<7 { puffs.append((22, Float(k) * 45 + 45)) }
            for k in 0..<4 { puffs.append((-8, Float(k) * 40 + 120)) }
            for (up, round) in puffs {
                let (p, _) = onHead(H, up: degrees(up), round: degrees(round), out: 0.02)
                parts.append(Part("curl", .ball, .hair, at: c + p, half: SIMD3(repeating: 0.29), detail: 8))
            }
            return parts
        case 3: // long: a shell, a rounded fall down the back and a lock either side of the face
            // The fall and the locks end at the top of the shoulders (`longHairBottom`), so turning the head
            // never swings them into the shoulders or the torso (`ToyFigurePersonTests`).
            var parts = [shell(front: 0.3, side: -0.3, back: -0.6)]
            // The shoulders stay put while a short or tall person's head is lower or higher: the hair ends at
            // the same height for everyone.
            let bottom = longHairBottom - person.lift, fallTop: Float = 0.25
            parts.append(Part("fall", .ball, .hair, at: c + [-H.x * 0.62, (fallTop + bottom) / 2, 0],
                              half: [0.34, (fallTop - bottom) / 2, H.z * 0.74], detail: 16))
            for s in [Float(-1), 1] {
                parts.append(Part("lock", .ball, .hair, at: c + [-0.14, (0.1 + bottom) / 2, s * (H.z + 0.02)],
                                  half: [0.3, (0.1 - bottom) / 2, 0.15], detail: 12))
            }
            return parts
        case 4: // bun: on top, or out the back under a cap
            let (p, _) = covered ? onHead(H, up: degrees(4), round: .pi, out: 0.16)
                                 : onHead(H, up: degrees(48), round: .pi, out: 0.18)
            return [short, Part("bun", .ball, .hair, at: c + p, half: SIMD3(repeating: 0.36), detail: 12)] + shortTufts
        case 5: // mohawk: a crest front to back (only its tail shows under a cap)
            let crest: [Float] = covered ? [166, 184, 202] : [62, 78, 94, 110, 126, 142, 158, 172]
            return crest.map { a in
                // An arc over the top: from ahead, up and over to the back (`a` degrees from ahead).
                let r = degrees(a)
                let d = SIMD3<Float>(cos(r), sin(r), 0)
                return Part("crest", .ball, .hair, at: c + d * (H + SIMD3(repeating: 0.08)), half: [0.24, 0.3, 0.14],
                            turn: Quat(angle: r - .pi / 2, axis: [0, 0, 1]), detail: 8)
            }
        case 6: // spiky: a shell and spikes standing out of the top (the shell alone under a cap)
            var parts = [short] + shortTufts
            guard !covered else { return parts }
            let spikes: [(Float, Float)] = [(84, 0), (62, 20), (62, -20), (58, 160), (56, 200), (66, 110), (66, 250)]
            for (up, round) in spikes {
                let (p, d) = onHead(H, up: degrees(up), round: degrees(round), out: 0.14)
                parts.append(Part("spike", .ball, .hair, at: c + p, half: [0.13, 0.32, 0.13], turn: pointing(d),
                                  detail: 8))
            }
            return parts
        default: // none
            return []
        }
    }

    /// The headwear's parts: the team cap (crown in the team colour, deep brim), the look's cap (the same shape
    /// in its own colour), a beanie with a rolled band and a pom, or a crown.
    static func headwearParts(_ wear: Headwear, person: Person, centre c: SIMD3<Float>) -> [Part] {
        let H = person.headHalf
        let lift = person.capLift
        // The crown is the plain cap's, a little roomier on a wider or squarer head so the head never shows
        // through it.
        let roomy: Float = person.headSquareness < 1 ? 0.08 : 0.06
        let crownSize = SIMD3<Float>(max(crownHalf.x, H.x + roomy), crownHalf.y, max(crownHalf.z, H.z + roomy))
        func cap(_ crown: Swatch, _ brim: Swatch) -> [Part] {
            [Part("crown", .ball, crown, at: [0, headUp + crownLift + lift, 0], half: crownSize, detail: 20),
             Part("brim", .box(corner: brimSize.y * 0.45), brim,
                  at: [brimCentre.x + crownSize.x - crownHalf.x, headUp + brimCentre.y + lift, 0],
                  half: brimSize / 2, turn: Quat(angle: -brimDip, axis: [0, 0, 1]), detail: 2)]
        }
        switch wear {
        case .teamCap: return cap(.paint, .deep)
        case .cap: return cap(.hat, .hatDeep)
        case .beanie:
            let dome = H + SIMD3(repeating: 0.12)
            return [Part("beanie", .blob(square: person.headSquareness, region: .above(0.12)), .hat, at: c,
                         half: dome, detail: 24),
                    Part("rib", .ring(tube: 0.13), .hatDeep, at: c + [0, dome.y * 0.14, 0],
                         half: [dome.x * 0.99, 0.13, dome.z * 0.99], detail: 24),
                    Part("pom", .ball, .cream, at: c + [0, dome.y + 0.12, 0], half: SIMD3(repeating: 0.26), detail: 12)]
        case .crown:
            let top = c.y + H.y * 0.82
            var parts = [Part("crownBand", .cylinder, .gold, at: [0, top, 0], half: [0.62, 0.16, 0.62], detail: 20)]
            for k in 0..<5 {
                let a = Float(k) * 2 * .pi / 5
                parts.append(Part("crownPoint", .ball, .gold, at: [cos(a) * 0.55, top + 0.26, sin(a) * 0.55],
                                  half: [0.12, 0.2, 0.12], detail: 8))
            }
            return parts
        case .none: return []
        }
    }

    /// Glasses (round rubber frames over the painted eyes, a bridge and arms back to the ears) and headphones (a
    /// band over the top, over a cap if worn, and a cup on each ear).
    static func extraParts(_ person: Person, wear: Headwear, centre c: SIMD3<Float>) -> [Part] {
        let H = person.headHalf
        switch person.extra {
        case 1:
            var parts: [Part] = []
            let r = paintedEyeRadius * 1.25 * H.z
            let eye = face(head: person.head).eye
            let ahead = max(0, 1 - eye.x * eye.x - eye.y * eye.y).squareRoot()
            var lens = SIMD3<Float>.zero
            for s in [Float(-1), 1] {
                // The ring stands just in front of the painted eye, facing ahead.
                lens = c + SIMD3(ahead, eye.y, s * eye.x) * H + [0.08, 0, 0]
                parts.append(Part("lens", .ring(tube: 0.05), .rubber, at: lens, half: [r, 0.05, r],
                                  turn: Quat(angle: .pi / 2, axis: [0, 0, 1]), detail: 16))
                // An arm from the ring's outer edge back to the ear.
                let from = SIMD3<Float>(lens.x, lens.y, s * (abs(lens.z) + r * 0.9))
                let to = SIMD3<Float>(c.x - 0.05, lens.y, s * H.z * 1.0)
                let d = from - to
                parts.append(Part("arm", .box(corner: 0.03), .rubber, at: (from + to) / 2,
                                  half: [simd_length(d) / 2, 0.035, 0.035],
                                  turn: Quat(angle: atan2(-d.z, d.x), axis: [0, 1, 0]), detail: 1))
            }
            parts.append(Part("bridge", .box(corner: 0.03), .rubber, at: [lens.x - 0.02, lens.y + 0.05, 0],
                              half: [0.04, 0.04, max(0.06, abs(lens.z) - r + 0.02)], detail: 1))
            return parts
        case 4:
            // Over a cap the band rides wide of its crown and the cups stand out to meet it.
            let capped = wear == .teamCap || wear == .cap
            let wide = capped ? max(crownHalf.z, H.z + 0.08) + 0.25 : H.z + (wear == .beanie ? 0.24 : 0.12)
                + (person.hair == 0 ? 0 : hairProud)
            let cupY = c.y - 0.08
            let tall = capped ? crownLift + person.capLift - person.lift + crownHalf.y + 0.18 + 0.08
                : H.y + 0.08 + (person.hair == 0 ? 0 : hairProud + 0.06) + (wear == .beanie ? 0.4 : 0)
            let cupAt = capped ? wide - 0.12 : H.z + 0.07
            let cupHalf: Float = capped ? 0.2 : 0.1
            var parts = [Part("band", .ring(tube: 0.08, arc: .pi), .rubber, at: [c.x, cupY, c.z],
                              half: [tall, 0.08, wide], turn: Quat(angle: .pi / 2, axis: [0, 0, 1]), detail: 24)]
            for s in [Float(-1), 1] {
                parts.append(Part("cup", .cylinder, .rubber, at: [c.x - 0.02, cupY, s * cupAt],
                                  half: [0.3, cupHalf, 0.3], turn: Quat(angle: .pi / 2, axis: [1, 0, 0]), detail: 16))
            }
            return parts
        default:
            return []
        }
    }
}
