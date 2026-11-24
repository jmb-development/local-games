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
/// - the head's shape (the look's four heads), its skin, ears, a small nose and a painted face (eyes, brows,
///   mouth, cheeks, freckles, facial hair) on the front half of the head;
/// - the hair, as sculpted 3D pieces for each style and cut (a shell over the head and locks along its edge,
///   sideburns, a fringe, curls, buns, a ponytail or braids), built to show under a team cap at the sides and back,
///   so a cap never hides who someone is;
/// - glasses, headphones, a headband and earrings (the look's extras), and, when no team cap is worn, the look's
///   own cap or beanie, or a crown;
/// - the build (torso and limbs thinner or broader), the shape (a round middle or broad shoulders) and the height
///   (the head higher or lower over a longer or shorter torso; the legs, the shoulders and every joint stay put);
/// - the kit below the team's: an undershirt's sleeves down the forearms, socks and shoes (their colours are the
///   atlas's, `ToyFigurePalette.person`).
///
/// Still ten meshes a figure in one material: the hair, the hat and the extras are parts of the head's mesh. The
/// headwear is its own slot (`Headwear`, and a cosmetic hat, `Cosmetics`) and a held thing (the oven mitt, or a
/// cosmetic held item) its own parts on a forearm, so later cosmetics can swap a hat or a held item without
/// touching the rest.
extension ToyFigure {
    // MARK: The person

    /// The parts of a look that shape the 3D figure (the colours and the face are painted, `Atlas`).
    public struct Person: Hashable, Sendable {
        public var head: Int
        public var hair: Int
        public var extra: Int
        public var build: Int
        public var height: Int
        /// The cut within the hair style (`AvatarLook.cutNames(hair:)`; wrapped round the style's own cuts).
        public var cut: Int
        /// Straight, round (a fuller middle) or broad (wider shoulders).
        public var shape: Int
        /// Whether an undershirt's sleeves cover the forearms (its colour is the atlas's).
        public var undershirt: Bool

        public init(head: Int = 0, hair: Int = 0, extra: Int = 0, build: Int = 0, height: Int = 0, cut: Int = 0,
                    shape: Int = 0, undershirt: Bool = false) {
            self.head = head
            self.hair = hair
            self.extra = extra
            self.build = build
            self.height = height
            self.cut = cut
            self.shape = shape
            self.undershirt = undershirt
        }

        public init(_ look: AvatarLook) {
            self.init(head: look.head, hair: look.hair, extra: look.extra, build: look.build, height: look.height,
                      cut: look.cutIndex, shape: look.shape, undershirt: look.undershirt > 0)
        }

        /// The torso as built for this person, in the chest's frame, as rounded boxes: the torso itself (its build,
        /// `torsoScale`, and its height, `lift`), and its shape's extra (`bodyParts`: a round middle out in front, a
        /// broad chest out to the sides). For keeping a pose's arms clear of it (Spoon Ball's batter).
        public var torso: Torso {
            let ts = torsoScale
            let top = torsoTop + lift * Person.torsoFollowsLift
            let depth = torsoDepth * ts.x, width = torsoWidth * ts.y
            var parts: Torso = [([0, (top + torsoBottom) / 2, 0], [depth / 2, (top - torsoBottom) / 2, width / 2],
                                 torsoCorner)]
            if shape == 1 {
                let half = SIMD3<Float>(depth * 0.46, 0.62, width * 0.48)
                parts.append(([depth * 0.16, 0.3, 0], half, min(half.x, min(half.y, half.z))))
            }
            if shape == 2 { parts.append(([0, top - 0.42, 0], [depth / 2 + 0.02, 0.38, width / 2 + 0.14], 0.36)) }
            return parts
        }

        /// Names the person's meshes in the caches.
        public var key: String { "\(headKey)-b\(build)-p\(shape)-u\(undershirt ? 1 : 0)" }
        /// Names the head's mesh: everything the head model shows (not the body's build, shape or sleeves).
        public var headKey: String { "h\(head)-r\(hair)-c\(cutIndex)-x\(extra)-t\(height)" }

        /// The cut wrapped round the style's own cuts.
        public var cutIndex: Int { max(cut, 0) % AvatarLook.cutNames(hair: hair).count }

        /// The head's half-sizes (ahead, up, across) and how square it is (1 a plain ellipsoid; lower is squarer).
        /// Round, soft square, tall and wide, as in the 2D portrait, each far enough from the round head to read
        /// as its own shape at the editor's size (a blocky square jaw, a long oval, a broad flat head), and close
        /// enough that the cap still fits every one (`ToyFigurePersonTests`).
        public var headHalf: SIMD3<Float> {
            switch head {
            case 1: return [0.95, 0.92, 1.0]
            case 2: return [0.84, 1.12, 0.84]
            case 3: return [0.95, 0.82, 1.14]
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

        /// Whether the hair covers the ears (a bob): they are left off rather than poking through it.
        var hidesEars: Bool { hair == 3 && cutIndex == 3 }
    }

    /// What a figure wears on its head: the team cap, the look's own cap or beanie (no team cap), a crown, a
    /// cosmetic hat (`Cosmetics.hat`), or nothing. Its own slot, so an earned hat replaces it and nothing else.
    public enum Headwear: Sendable, Equatable {
        case teamCap, cap, beanie, crown, none
        case cosmetic(Hat)

        /// What `person` wears in `outfit`: a cosmetic hat when there is one (over the team cap only if the hat
        /// says so); otherwise the team's cap over everything; otherwise the look's own hat style, or the crown
        /// extra.
        public static func of(_ person: Person, outfit: Outfit, cosmetics: Cosmetics = .none) -> Headwear {
            if let hat = cosmetics.hat, !outfit.cap || hat.overTeamCap { return .cosmetic(hat) }
            if outfit.cap { return .teamCap }
            switch person.hair {
            case 7: return .cap
            case 8: return .beanie
            default: return person.extra == 5 ? .crown : .none
            }
        }

        /// Whether it covers the top of the head (the hair then shows only below it).
        public var coversTop: Bool {
            switch self {
            case .teamCap, .cap, .beanie: return true
            case .cosmetic(let hat): return hat.coversTop
            case .crown, .none: return false
            }
        }

        /// Whether it is a peaked cap (headphones then ride wide of its crown).
        var isCap: Bool { self == .teamCap || self == .cap }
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

    /// The painted face on the round head, in the head's sphere (z across to the figure's right, y up), in toy
    /// proportions: the eyes' middles a little below the middle of the head (where a toy's eyes sit, not down by
    /// the chin) and their radius; the mouth's middle, low enough to leave a nose between them; the brows above
    /// the eyes. Low enough that the game's 26 to 35 degree cameras still see most of each eye under the person's
    /// cap brim (`ToyFigurePersonTests`). `face(head:)` moves them for the other heads.
    ///
    /// The eye's radius is the 2D portrait's (about 0.11 of the head's radius) made a little bolder so a deep
    /// fielder's eyes are still a few pixels across: small, well-spaced dots on a toy head. At 0.21 (before the
    /// Nov 24 fix) the eyes were nearly twice the portrait's, so happy arcs met across the nose in one dark band,
    /// sleepy arcs read as a moustache and the dots filled the glasses' lenses.
    public static let paintedEye = SIMD2<Float>(0.37, -0.14)
    public static let paintedEyeRadius: Float = 0.13
    /// The glasses' lens (the rim's middle) on the round head, in the head's sphere: about the portrait's (0.24 of
    /// the head), so the painted eye sits inside it with skin showing round it.
    public static let glassesLensRadius: Float = 0.26
    /// The rim's tube: thin wire, not goggles.
    public static let glassesRimTube: Float = 0.035
    public static let paintedMouth: Float = -0.55
    public static let paintedBrow: Float = 0.14

    /// The painted face on `head` (one of the look's heads): the eyes, mouth and brows at the same height below the
    /// head's middle and the eyes the same distance apart as on the round head (a flatter head has them lower in
    /// its sphere, a wider one closer in it), so the face keeps its proportions and the brim clears the eyes on
    /// every head.
    public static func face(head: Int) -> (eye: SIMD2<Float>, mouth: Float, brow: Float) {
        let half = Person(head: head).headHalf
        let k = headRadius / half.y
        return ([paintedEye.x * headRadius / half.z, max(paintedEye.y * k, -0.6)], max(paintedMouth * k, -0.84),
                paintedBrow * k)
    }

    /// Where the nose sits on `head` (in the head's sphere, like `face(head:)`): just under the eyes' line, between
    /// them, so a pair of glasses' bridge rests on it and a moustache sits under it.
    public static func noseHeight(head: Int) -> Float {
        let placed = face(head: head)
        return placed.eye.y - (placed.eye.y - placed.mouth) * 0.42
    }

    // MARK: Models

    /// The forearm's radius and the hand's half-sizes (thick, long, wide) on an average build: a slimmer forearm
    /// than the plain figure's rounded rod, ending in a rounded mitten of a hand with a thumb, its middle where the
    /// plain figure's hand was (`foreArm` down the forearm), so every grip and reach is the same.
    public static let personForearmRadius: Float = 0.235
    public static let personHand = SIMD3<Float>(0.25, 0.3, 0.29)

    /// The figure's models in `outfit` as `person`: the same ten joints, the same shadow casters and the same
    /// mitt swap as `models(_:)`, every part painted from the atlas (`mesh(_:atlas:)`), with `cosmetics` (a hat
    /// in the headwear slot, a held item in a hand) when given.
    public static func models(_ outfit: Outfit, person: Person, cosmetics: Cosmetics = .none) -> [Model] {
        let ts = person.torsoScale, ls = person.limbScale
        func rod(_ name: String, _ swatch: Swatch, length: Float, radius: Float, from top: Float = 0) -> Part {
            Part(name, .box(corner: radius * 0.96), swatch, at: [0, top - length / 2, 0],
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
        chest += bodyParts(person, top: top, depth: depth, width: width)

        var all = [Model(name: "chestModel", joint: "chest", parts: chest, castsShadow: true, showing: .always),
                   Model(name: "headModel", joint: "head",
                         parts: headParts(person, outfit: outfit, torsoTop: top, cosmetics: cosmetics),
                         castsShadow: true, showing: .always)]
        let foreRadius = personForearmRadius * ls
        for (side, name) in [(Side.left, "Left"), (.right, "Right")] {
            // A team-colour sleeve with a deep hem at its end.
            let sleeve = rod("sleeve", .paint, length: upperArm, radius: armRadius * ls)
            let hem = Part("hem", .ring(tube: 0.06), .deep, at: [0, -upperArm + 0.06, 0],
                           half: [armRadius * ls + 0.01, 0.06, armRadius * ls + 0.01], detail: 12)
            all.append(Model(name: "sleeve\(name)", joint: "upper\(name)", parts: [sleeve, hem],
                             castsShadow: false, showing: .always))
            // The forearm (bare skin, or an undershirt's sleeve) down to the wrist, and the hand.
            let forearm = rod("forearm", person.undershirt ? .under : .skin, length: foreArm - 0.32, radius: foreRadius)
            let hand = handParts(side: side, scale: ls)
            let held = cosmetics.held.flatMap { $0.side == side ? heldParts($0) : nil } ?? []
            all.append(Model(name: side == outfit.mitt ? "bareForearm" : "forearm\(name)", joint: "fore\(name)",
                             parts: [forearm] + hand + held, castsShadow: false,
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
                             parts: [rod("shin", .deep, length: shin - 0.3, radius: legRadius * ls), sockPart(scale: ls)],
                             castsShadow: false, showing: .always))
            all.append(Model(name: "foot\(name)", joint: "foot\(name)", parts: shoeParts(), castsShadow: false,
                             showing: .always))
        }
        return all
    }

    /// The hand at the end of a forearm, in its frame (palm toward +X): a rounded mitten and a thumb toward the
    /// body's middle.
    static func handParts(side: Side, scale ls: Float) -> [Part] {
        let k = (1 + ls) / 2
        return [Part("hand", .ball, .skin, at: [0.02, -foreArm, 0], half: personHand * k, detail: 12),
                Part("thumb", .ball, .skin, at: [0.13 * k, -foreArm + 0.1, -side.sign * 0.2 * k],
                     half: SIMD3<Float>(0.11, 0.15, 0.11) * k, turn: Quat(angle: side.sign * 0.5, axis: [1, 0, 0]),
                     detail: 8)]
    }

    /// The bottom of a shin, in its frame: the sock (its own colour, or the legs' when no socks show).
    static func sockPart(scale ls: Float) -> Part {
        Part("sock", .box(corner: legRadius * ls), .sock, at: [0, -shin + 0.06, 0],
             half: [legRadius * ls + 0.02, 0.26, legRadius * ls + 0.02], detail: 2)
    }

    /// The shoe, in the foot's frame (from the ankle): the upper in the shoe colour, its sole and toe in the sole
    /// colour. The upper is where the plain shoe is and the sole's bottom where its bottom is, so the soles stay
    /// on the table.
    static func shoeParts() -> [Part] {
        let sole: Float = -shoeDrop - shoe.y / 2
        return [Part("shoe", .box(corner: shoeCorner), .shoe, at: [shoeAhead, -shoeDrop, 0],
                     half: [shoe.x / 2 - 0.02, shoe.y / 2 - 0.03, shoe.z / 2 - 0.02], detail: 2),
                Part("toe", .ball, .sole, at: [shoeAhead + shoe.x / 2 - 0.2, sole + 0.13, 0],
                     half: [0.2, 0.12, shoe.z / 2 - 0.01], detail: 12),
                Part("sole", .box(corner: 0.05), .sole, at: [shoeAhead, sole + 0.05, 0],
                     half: [shoe.x / 2, 0.05, shoe.z / 2], detail: 1)]
    }

    /// The chest's extra shaping: rounded shoulders that hide the arms' joint, a collar, and a round middle or
    /// broad shoulders (`Person.shape`).
    static func bodyParts(_ person: Person, top: Float, depth: Float, width: Float) -> [Part] {
        let ls = person.limbScale
        let broad: Float = person.shape == 2 ? 1.4 : 1
        var parts: [Part] = []
        for s in [Float(-1), 1] {
            parts.append(Part("shoulder", .ball, .paint, at: [0, shoulderUp, s * shoulderHalf],
                              half: SIMD3(repeating: armRadius * ls * 1.1 * broad),
                              detail: 12))
        }
        parts.append(Part("collar", .ring(tube: 0.07), .deep, at: [0, top - 0.03, 0],
                          half: [min(0.42, depth / 2 - 0.04), 0.07, 0.44], detail: 12))
        if person.shape == 1 {
            parts.append(Part("middle", .ball, .paint, at: [depth * 0.16, 0.3, 0],
                              half: [depth * 0.46, 0.62, width * 0.48], detail: 12))
        }
        if person.shape == 2 {
            parts.append(Part("chest", .box(corner: 0.36), .paint, at: [0, top - 0.42, 0],
                              half: [depth / 2 + 0.02, 0.38, width / 2 + 0.14], detail: 2))
        }
        return parts
    }

    /// The head's parts in the head joint's frame: the head (its painted front and plain back), ears, nose and
    /// neck, then the hair, the headwear and the extras.
    static func headParts(_ person: Person, outfit: Outfit, torsoTop: Float, cosmetics: Cosmetics = .none) -> [Part] {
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
        if !person.hidesEars {
            for s in [Float(-1), 1] {
                // Standing clear of any hair over the side of the head (the shell is `hairProud` out), so an ear is
                // either cleanly out of the hair or not there, never a patch poking through it.
                parts.append(Part("ear", .ball, .skin, at: c + [-0.06, -0.12, s * (H.z + 0.03)],
                                  half: [0.15, 0.22, 0.13], detail: 8))
            }
        }
        // A small round nose between the painted eyes and mouth: it catches the light in a close shot and is
        // gone at a fielder's size.
        let noseY = noseHeight(head: person.head)
        let noseOut = max(0, 1 - noseY * noseY).squareRoot()
        parts.append(Part("nose", .ball, .skin, at: c + SIMD3(noseOut * H.x - 0.03, noseY * H.y, 0),
                          half: [0.12, 0.1, 0.12], detail: 8))

        let wear = Headwear.of(person, outfit: outfit, cosmetics: cosmetics)
        parts += hairParts(person, under: wear, centre: c)
        parts += headwearParts(wear, person: person, centre: c)
        parts += extraParts(person, wear: wear, centre: c)
        return parts
    }

    /// A point on (or `out` beyond) a head of half-sizes `H` at elevation `up` and azimuth `round` (radians; 0
    /// ahead, pi/2 the figure's right), and the direction to it.
    static func onHead(_ H: SIMD3<Float>, up: Float, round: Float, out: Float) -> (SIMD3<Float>, SIMD3<Float>) {
        let d = SIMD3<Float>(cos(up) * cos(round), sin(up), cos(up) * sin(round))
        return (d * (H + SIMD3(repeating: out)), d)
    }

    /// A turn taking +Y onto `d`.
    static func pointing(_ d: SIMD3<Float>) -> Quat {
        let y = SIMD3<Float>(0, 1, 0), n = simd_normalize(d)
        let axis = simd_cross(y, n)
        let s = simd_length(axis)
        guard s > 1e-5 else { return n.y > 0 ? .identity : Quat(angle: .pi, axis: [1, 0, 0]) }
        return Quat(angle: atan2(s, simd_dot(y, n)), axis: axis / s)
    }

    static func degrees(_ d: Float) -> Float { d * .pi / 180 }

    /// A point on the head's true surface (the squared-off one too) at polar angle `theta` (from straight up) and
    /// azimuth `phi` (from ahead toward the figure's right), with the surface's outward normal there and the way
    /// down the surface.
    static func surface(_ person: Person, theta: Float, phi: Float) -> (p: SIMD3<Float>, n: SIMD3<Float>, down: SIMD3<Float>) {
        let H = person.headHalf, e = person.headSquareness
        let d = SIMD3<Float>(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))
        func shaped(_ v: Float) -> Float { v == 0 ? 0 : (v < 0 ? -1 : 1) * pow(abs(v), e) }
        func slope(_ v: Float) -> Float { v == 0 ? 0 : (v < 0 ? -1 : 1) * pow(abs(v), 2 - e) }
        let p = SIMD3(shaped(d.x), shaped(d.y), shaped(d.z)) * H
        let raw = SIMD3(slope(d.x), slope(d.y), slope(d.z)) / H
        let n = simd_length(raw) > 1e-6 ? simd_normalize(raw) : d
        let along = SIMD3<Float>(cos(theta) * cos(phi), -sin(theta), cos(theta) * sin(phi)) * H
        var down = along - n * simd_dot(along, n)
        down = simd_length(down) > 1e-6 ? simd_normalize(down) : SIMD3(0, -1, 0)
        return (p, n, down)
    }

    /// One sculpted lock of hair: a long, flattened ellipsoid lying on the head, rooted at polar angle `theta` and
    /// azimuth `phi` (degrees) and hanging `length` down the surface (most of it below the root), `width` across
    /// and `thick` out from it, standing `out` off the head, tipped `tilt` degrees across (a swept lock).
    static func lock(_ person: Person, centre c: SIMD3<Float>, theta: Float, phi: Float, length: Float,
                     width: Float, thick: Float, out: Float, tilt: Float = 0, name: String = "lock") -> Part {
        let s = surface(person, theta: degrees(theta), phi: degrees(phi))
        let across = simd_normalize(simd_cross(s.down, s.n))
        let t = degrees(tilt)
        let down = simd_normalize(s.down * cos(t) + across * sin(t))
        // The lock's frame: +X out of the head, +Y up along the lock, +Z across (right-handed).
        let x = s.n, y = -down, z = simd_cross(x, y)
        let at = c + s.p + s.n * out + down * (length * 0.3)
        return Part(name, .ball, .hair, at: at, half: [thick, length / 2, width / 2], turn: Quat(columns: x, y, z),
                    detail: 8)
    }

    /// The hair for `person.hair` and its cut, shaped to show under `wear`: with the top covered, only what
    /// reaches out below a cap (the sides and back of the hair and their locks, sideburns, curls round the sides,
    /// a fringe under the brim, a bun, a ponytail or braids out the back, long hair down it).
    static func hairParts(_ person: Person, under wear: Headwear, centre c: SIMD3<Float>) -> [Part] {
        let H = person.headHalf, sq = person.headSquareness
        let covered = wear.coversTop
        let cut = person.cutIndex
        // Under a hat the hair sits closer to the head (only its lower band shows, so it reads as hair, not a
        // helmet), and only the band below the hat is kept, so it never pokes up through the crown of a cap on a
        // wide or square head.
        func region(front: Float, side: Float, back: Float) -> Region {
            covered ? .band(front: front, side: side, back: back, top: 0.3) : .hairline(front: front, side: side, back: back)
        }
        func shell(front: Float, side: Float, back: Float, proud: Float? = nil) -> Part {
            let p = proud ?? (covered ? hairProudUnderHat : hairProud)
            return Part("hair", .blob(square: sq, region: region(front: front, side: side, back: back)), .hair, at: c,
                        half: H + SIMD3(repeating: p), detail: 20)
        }
        let proud = covered ? hairProudUnderHat : hairProud
        /// Locks along the shell's lower edge from azimuth `from` to `to` (degrees, going round the back), every
        /// `step`, long and short in turn and tipped alternately, so the edge is a run of sculpted locks rather
        /// than a cut line.
        func edge(front: Float, side: Float, back: Float, from: Float = 104, to: Float = 258, step: Float = 22,
                  length: Float = 0.28, width: Float = 0.44, sway: Float = 8, skipEars: Bool = true) -> [Part] {
            let r = Region.hairline(front: front, side: side, back: back)
            var parts: [Part] = []
            var k = 0
            for phi in stride(from: from, through: to, by: step) {
                defer { k += 1 }
                // Not over the ears (they stand out of the hair) unless the hair is long enough to cover them.
                if skipEars, abs(abs(phi - 180) - 90) < 12 { continue }
                let span = regionSpan(r, phi: degrees(phi))
                // Rooted well up inside the shell's edge and wide enough to overlap the next, so the edge is one
                // scalloped run of hair, never beads on the skin.
                // Under a cap they sit lower and sunk into the shell, so only their rounded lower ends show: a
                // scalloped edge rather than flakes over the hair seen side on in the batting shot.
                let theta = span.bottom * 180 / .pi - (covered ? 6 : 14)
                let long = k % 2 == 0
                parts.append(lock(person, centre: c, theta: theta, phi: phi, length: long ? length : length * 0.78,
                                  width: width, thick: covered ? 0.07 : 0.09, out: covered ? 0 : proud * 0.75,
                                  tilt: long ? sway : -sway))
            }
            return parts
        }
        /// Sideburns in front of the ears, `length` long.
        func sideburns(_ length: Float = 0.34, from theta: Float = 90) -> [Part] {
            [Float(-1), 1].map { s in
                lock(person, centre: c, theta: theta, phi: s * 68, length: length, width: 0.14, thick: 0.06,
                     out: proud * 0.5, name: "sideburn")
            }
        }
        /// A fringe of locks across the forehead, below a cap's brim (or the bare hairline), swept by `sweep`
        /// degrees.
        func fringe(theta: Float, count: Int = 5, spread: Float = 40, length: Float = 0.3, sweep: Float = 0) -> [Part] {
            (0..<count).map { k in
                let phi = -spread + 2 * spread * Float(k) / Float(max(count - 1, 1))
                return lock(person, centre: c, theta: theta + (k % 2 == 0 ? 0 : 3), phi: phi, length: length,
                            width: 0.27, thick: 0.08, out: proud * 0.6, tilt: sweep + (k % 2 == 0 ? 4 : -4),
                            name: "fringe")
            }
        }
        /// Round curls on the head at (elevation, azimuth) degrees.
        func curls(_ at: [(Float, Float)], radius: Float, out: Float = 0.02) -> [Part] {
            at.map { (up, round) in
                let (p, _) = onHead(H, up: degrees(up), round: degrees(round), out: out)
                return Part("curl", .ball, .hair, at: c + p, half: SIMD3(repeating: radius), detail: 8)
            }
        }
        /// A tie in the hat colour (round a ponytail, a bun or a braid's end).
        func tie(_ at: SIMD3<Float>, _ r: Float) -> Part {
            Part("tie", .ball, .hat, at: at, half: [r, r * 0.7, r], detail: 8)
        }
        /// The bottom of long hair, for this head's height (the shoulders stay put).
        let bottom = longHairBottom - person.lift

        switch person.hair {
        case 1, 7, 8: // short (and what shows under the look's own cap or beanie)
            switch cut {
            case 1: // side part: a swept lock across the forehead from one side, and fuller on that side
                var parts = [shell(front: 0.3, side: -0.1, back: -0.5)]
                parts += edge(front: 0.3, side: -0.1, back: -0.5) + sideburns()
                let theta: Float = covered ? 74 : 60
                parts.append(lock(person, centre: c, theta: theta, phi: 14, length: 0.52, width: 0.36, thick: 0.1,
                                  out: proud * 0.6, tilt: 68, name: "swoop"))
                parts.append(lock(person, centre: c, theta: theta + 4, phi: 40, length: 0.42, width: 0.3,
                                  thick: 0.09, out: proud * 0.6, tilt: 50, name: "swoop"))
                if !covered {
                    parts.append(lock(person, centre: c, theta: 40, phi: -30, length: 0.8, width: 0.5, thick: 0.1,
                                      out: proud, tilt: 75, name: "swoop"))
                }
                return parts
            case 2: // crop: close all over, high at the back, no locks, short sideburns
                return [shell(front: 0.4, side: 0.02, back: -0.3, proud: 0.035)] + sideburns(0.2, from: 87)
            case 3: // fringe: locks across the forehead, below the brim under a cap
                var parts = [shell(front: 0.25, side: -0.1, back: -0.55)]
                parts += edge(front: 0.25, side: -0.1, back: -0.55) + sideburns()
                // Short enough to stop above the brows (the eyes sit near the head's middle).
                parts += fringe(theta: covered ? 72 : 64, count: covered ? 5 : 6, spread: covered ? 40 : 48,
                                length: covered ? 0.22 : 0.3)
                return parts
            default: // short: scalloped locks round the sides and back, sideburns, a swept fringe when bare
                var parts = [shell(front: 0.32, side: -0.08, back: -0.55)]
                parts += edge(front: 0.32, side: -0.08, back: -0.55) + sideburns()
                if !covered { parts += fringe(theta: 70, count: 4, spread: 30, length: 0.3, sweep: 22) }
                return parts
            }
        case 2: // curly
            switch cut {
            case 1: // big curls: bigger puffs and a round mass behind
                var parts = [shell(front: 0.36, side: -0.1, back: -0.5)]
                var at: [(Float, Float)] = []
                if !covered {
                    for k in 0..<6 { at.append((58, Float(k) * 60 + 30)) }
                    at.append((86, 0))
                }
                for k in 0..<7 { at.append((20, Float(k) * 42 + 54)) }
                for k in 0..<5 { at.append((-10, Float(k) * 36 + 108)) }
                parts += curls(at, radius: 0.34, out: 0.08)
                parts.append(Part("curl", .ball, .hair, at: c + [-H.x * 0.55, -0.12, 0],
                                  half: [0.55, 0.6, H.z * 0.85], detail: 16))
                return parts
            case 2: // coils: many small tight curls
                var parts = [shell(front: 0.38, side: -0.05, back: -0.5)]
                var at: [(Float, Float)] = []
                let rows: [Float] = covered ? [-6, 10, 25] : [-6, 12, 30, 50, 70]
                for (i, up) in rows.enumerated() {
                    let step: Float = covered ? 40 : up > 45 ? 51 : up > 25 ? 34 : 30
                    let start: Float = up > 30 ? 0 : 56
                    let end: Float = up > 30 ? 359 : 304
                    for round in stride(from: start + Float(i % 2) * step / 2, through: end, by: step) {
                        at.append((up, round))
                    }
                }
                if !covered { at.append((88, 0)) }
                parts += curls(at, radius: 0.17, out: 0.03)
                return parts
            case 3: // curly top: close sides, the curls on top (peeking under the brim with a cap)
                var parts = [shell(front: 0.4, side: 0.02, back: -0.3, proud: 0.035)] + sideburns(0.2, from: 87)
                if covered {
                    parts += curls([(15, -40), (17, -14), (17, 14), (15, 40)], radius: 0.2, out: 0.02)
                    parts += curls([(8, 150), (8, 180), (8, 210)], radius: 0.22, out: 0.0)
                } else {
                    var at: [(Float, Float)] = [(88, 0)]
                    for k in 0..<6 { at.append((64, Float(k) * 60)) }
                    for k in 0..<8 { at.append((40, Float(k) * 45 + 22)) }
                    parts += curls(at, radius: 0.28, out: 0.04)
                }
                return parts
            default: // curly: a close shell and puffs over it, round the sides and back under a cap
                var parts = [shell(front: 0.36, side: -0.02, back: -0.5)]
                var at: [(Float, Float)] = []
                if !covered {
                    for k in 0..<5 { at.append((62, Float(k) * 72 + 36)) }
                    at.append((88, 0))
                }
                for k in 0..<7 { at.append((22, Float(k) * 45 + 45)) }
                for k in 0..<4 { at.append((-8, Float(k) * 40 + 120)) }
                parts += curls(at, radius: 0.29)
                return parts
            }
        case 3: // long
            // Everything ends at the top of the shoulders (`longHairBottom`), so turning the head never swings
            // it into the shoulders or the torso (`ToyFigurePersonTests`).
            switch cut {
            case 1: // ponytail: pulled back, tied out the back and falling down it
                var parts = [shell(front: 0.3, side: -0.05, back: -0.4)] + sideburns(0.26, from: 88)
                let up: Float = covered ? 2 : 22
                let (p, d) = onHead(H, up: degrees(up), round: .pi, out: 0.06)
                parts.append(tie(c + p, 0.17))
                let root = c + p + d * 0.1
                let tail: [(Float, Float)] = [(0.27, 0.0), (0.25, 0.42), (0.2, 0.8)]
                let drop = max(0.6, root.y - c.y - (bottom + 0.12))
                for (k, (r, f)) in tail.enumerated() {
                    let y = root.y - 0.18 - f * (drop - 0.25)
                    parts.append(Part("tail", .ball, .hair, at: [root.x - 0.06 - Float(k) * 0.02, y, 0],
                                      half: [r * 0.8, r * 1.35, r], detail: 12))
                }
                return parts
            case 2: // braids: one down each side behind the ear, tied at the end
                var parts = [shell(front: 0.3, side: -0.3, back: -0.6)]
                parts += edge(front: 0.3, side: -0.3, back: -0.6, from: 130, to: 230, step: 25, length: 0.32,
                              skipEars: false)
                for s in [Float(-1), 1] {
                    let top: Float = -0.15
                    let n = 5
                    for k in 0..<n {
                        let f = Float(k) / Float(n - 1)
                        let y = top + (bottom + 0.12 - top) * f
                        parts.append(Part("braid", .ball, .hair, at: c + [-0.22, y, s * (H.z - 0.02)],
                                          half: [0.15, 0.13, 0.14] * (1 - f * 0.15), detail: 8))
                    }
                    parts.append(tie(c + [-0.22, bottom + 0.02, s * (H.z - 0.02)], 0.09))
                }
                return parts
            case 3: // bob: down to the jaw all round, with a rounded, rolled-under edge
                var parts = [shell(front: 0.3, side: -0.5, back: -0.55)]
                parts += edge(front: 0.3, side: -0.5, back: -0.55, from: 60, to: 300, step: 20, length: 0.28,
                              width: 0.32, sway: 4, skipEars: false)
                if !covered { parts += fringe(theta: 68, count: 5, spread: 36, length: 0.34) }
                return parts
            default: // long: a shell, a rounded fall down the back and a lock either side of the face
                var parts = [shell(front: 0.3, side: -0.3, back: -0.6)]
                let fallTop: Float = 0.25
                parts.append(Part("fall", .ball, .hair, at: c + [-H.x * 0.62, (fallTop + bottom) / 2, 0],
                                  half: [0.34, (fallTop - bottom) / 2, H.z * 0.74], detail: 16))
                for s in [Float(-1), 1] {
                    parts.append(Part("lock", .ball, .hair, at: c + [-0.14, (0.1 + bottom) / 2, s * (H.z + 0.02)],
                                      half: [0.3, (0.1 - bottom) / 2, 0.15], detail: 12))
                }
                // Locks at the fall's foot, so its end is shaped rather than a round blob.
                for phi in [Float(150), 180, 210] {
                    let (p, _) = onHead(H, up: 0, round: degrees(phi), out: 0)
                    parts.append(Part("lock", .ball, .hair, at: c + [p.x * 0.75 - 0.05, bottom + 0.26, p.z * 0.6],
                                      half: [0.18, 0.24, 0.2], detail: 8))
                }
                return parts
            }
        case 4: // buns
            var parts = [shell(front: 0.32, side: -0.05, back: -0.5)] + sideburns(0.24, from: 88)
            func bun(up: Float, round: Float, out: Float, r: Float) -> [Part] {
                let (p, d) = onHead(H, up: degrees(up), round: degrees(round), out: out)
                return [Part("bun", .ball, .hair, at: c + p, half: SIMD3(repeating: r), detail: 12),
                        tie(c + p - d * (r * 0.75), r * 0.55)]
            }
            switch cut {
            case 1: // two buns: either side of the back under a cap, high on the sides bare
                if covered {
                    parts += bun(up: 8, round: 145, out: 0.12, r: 0.28) + bun(up: 8, round: 215, out: 0.12, r: 0.28)
                } else {
                    parts += bun(up: 50, round: 95, out: 0.14, r: 0.3) + bun(up: 50, round: -95, out: 0.14, r: 0.3)
                }
            case 2: // top knot: small and high (out the back of a cap)
                parts += covered ? bun(up: 16, round: 180, out: 0.1, r: 0.26) : bun(up: 74, round: 180, out: 0.12, r: 0.28)
            case 3: // low bun at the nape
                parts += bun(up: -22, round: 180, out: 0.14, r: 0.34)
            default: // bun: on top, or out the back under a cap
                parts += covered ? bun(up: 4, round: 180, out: 0.16, r: 0.36) : bun(up: 48, round: 180, out: 0.18, r: 0.36)
            }
            return parts
        case 5: // mohawk: a crest front to back (only its tail shows under a cap)
            let short = cut == 1
            var parts: [Part] = short ? [shell(front: 0.5, side: 0.15, back: -0.2, proud: 0.03)] : []
            let crest: [Float] = covered ? [166, 184, 202] : (short ? [70, 90, 110, 130, 150, 170] : [62, 78, 94, 110, 126, 142, 158, 172])
            parts += crest.map { a in
                // An arc over the top: from ahead, up and over to the back (`a` degrees from ahead).
                let r = degrees(a)
                let d = SIMD3<Float>(cos(r), sin(r), 0)
                return Part("crest", .ball, .hair, at: c + d * (H + SIMD3(repeating: short ? 0.03 : 0.08)),
                            half: short ? [0.22, 0.2, 0.14] : [0.24, 0.3, 0.14],
                            turn: Quat(angle: r - .pi / 2, axis: [0, 0, 1]), detail: 8)
            }
            return parts
        case 6: // spiky
            var parts = [shell(front: 0.32, side: -0.08, back: -0.55)] + sideburns(0.28)
            if cut == 1 {
                // Messy: locks every which way round the edge, and tousled locks over the top bare.
                let r = Region.hairline(front: 0.32, side: -0.08, back: -0.55)
                let sways: [Float] = [28, -18, 40, -32, 12, -40, 22, -10, 34, -26]
                for (k, phi) in stride(from: Float(60), through: 300, by: 24).enumerated() {
                    if abs(abs(phi - 180) - 90) < 12 { continue }
                    let theta = regionSpan(r, phi: degrees(phi)).bottom * 180 / .pi - 13
                    parts.append(lock(person, centre: c, theta: theta, phi: phi, length: k % 3 == 0 ? 0.38 : 0.28,
                                      width: 0.36, thick: 0.09, out: proud * 0.75, tilt: sways[k % sways.count]))
                }
                if !covered {
                    for (k, (theta, phi)) in [(Float(28), Float(0)), (30, 120), (30, 240), (52, 40), (52, 160),
                                              (52, 280), (60, -20)].enumerated() {
                        parts.append(lock(person, centre: c, theta: theta, phi: phi, length: 0.5, width: 0.3,
                                          thick: 0.1, out: proud, tilt: sways[(k + 3) % sways.count] * 2))
                    }
                }
                return parts
            }
            parts += edge(front: 0.32, side: -0.08, back: -0.55)
            // Spikes standing out of the top (the shell and its locks alone under a cap).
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
    /// in its own colour), a beanie with a rolled band and a pom, a crown, or a cosmetic hat (`hatParts`).
    static func headwearParts(_ wear: Headwear, person: Person, centre c: SIMD3<Float>) -> [Part] {
        let H = person.headHalf
        switch wear {
        case .teamCap: return capParts(person, crown: .paint, brim: .deep)
        case .cap: return capParts(person, crown: .hat, brim: .hatDeep)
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
        case .cosmetic(let hat): return hatParts(hat, person: person, centre: c)
        case .none: return []
        }
    }

    /// A peaked cap on `person`'s head: the plain cap's crown (a little roomier on a wider or squarer head so the
    /// head never shows through it), raised over a taller head, ending in a rolled band where the brim joins it,
    /// and a rounded brim coming out of that band and tipping down a little, like a real cap's, rather than a flat
    /// board out of the crown's middle. The brim is as long as the plain cap's (the way the figure looks still
    /// reads at a fielder's size) and high enough that the game cameras see the eyes under it.
    static func capParts(_ person: Person, crown: Swatch, brim: Swatch) -> [Part] {
        let H = person.headHalf
        let lift = person.capLift
        let roomy: Float = person.headSquareness < 1 ? 0.1 : 0.06
        let crownSize = SIMD3<Float>(max(crownHalf.x, H.x + roomy), crownHalf.y, max(crownHalf.z, H.z + roomy))
        let mid = SIMD3<Float>(0, headUp + crownLift + lift, 0)
        // The crown is cut at `edge` of its half-height below its middle, where the band and the brim are.
        let edge = capEdge
        let bandAt = mid.y - edge * crownSize.y
        let bandRound = (1 - edge * edge).squareRoot()
        // The brim's back edge is tucked inside the crown at the band; its tip is where the plain cap's is.
        let front = crownSize.x * bandRound
        let length = capBrimLength, tip = front + capBrimReach
        let dip = capBrimDip
        let brimMid = SIMD3<Float>(tip - length / 2 * cos(dip), bandAt + capBrimRise + (tip - front) / 2 * sin(dip), 0)
        return [Part("crown", .blob(square: 1, region: .above(-edge)), crown, at: mid, half: crownSize, detail: 20),
                Part("band", .ring(tube: 0.065), crown, at: [0, bandAt + 0.02, 0],
                     half: [crownSize.x * bandRound - 0.02, 0.065, crownSize.z * bandRound - 0.02], detail: 20),
                Part("button", .ball, crown, at: mid + [0, crownSize.y - 0.02, 0], half: [0.11, 0.07, 0.11], detail: 8),
                Part("brim", .ball, brim, at: brimMid, half: [length / 2, capBrimThickness / 2, capBrimWidth / 2],
                     turn: Quat(angle: -dip, axis: [0, 0, 1]), detail: 12)]
    }

    /// The person's cap: where the crown ends (a fraction of its half-height below its middle), and the brim's
    /// length, how far it reaches past the crown's front, its thickness, its width and how far it tips down.
    public static let capEdge: Float = 0.3
    public static let capBrimLength: Float = 1.0
    public static let capBrimReach: Float = 0.55
    public static let capBrimThickness: Float = 0.16
    public static let capBrimWidth: Float = 1.4
    public static let capBrimDip: Float = 0.12
    /// How far the brim's middle stands above the band where it leaves the crown (it comes out of the band's
    /// upper half, so the crown's rim shows under it as the cap's edge).
    public static let capBrimRise: Float = 0.2

    /// Glasses (round rubber frames over the painted eyes, a bridge and arms back to the ears), headphones (a band
    /// over the top, over a cap if worn, and a cup on each ear), a headband (round the forehead, below a cap's
    /// brim) and earrings (a gold bead under each ear).
    static func extraParts(_ person: Person, wear: Headwear, centre c: SIMD3<Float>) -> [Part] {
        let H = person.headHalf
        let haired = person.hair != 0
        switch person.extra {
        case 1:
            // Each lens is centred on its painted eye and stands just off the face, tipped to follow the face's
            // curve round, so the rim sits on the face rather than floating ahead of it; the bridge rests over
            // the nose at the eyes' line, and an arm runs back from each lens's outer edge to the ear.
            var parts: [Part] = []
            let r = glassesLensRadius * H.z
            let eye = face(head: person.head).eye
            let ahead = max(0, 1 - eye.x * eye.x - eye.y * eye.y).squareRoot()
            // How far the face turns away at the eye (the lens tips by most of it).
            let yaw = atan2(eye.x * H.z, ahead * H.x) * 0.8
            var lens = SIMD3<Float>.zero
            for s in [Float(-1), 1] {
                lens = c + SIMD3(ahead, eye.y, s * eye.x) * H + SIMD3(cos(yaw), 0, s * sin(yaw)) * 0.07
                parts.append(Part("lens", .ring(tube: glassesRimTube), .rubber, at: lens,
                                  half: [r, glassesRimTube, r],
                                  turn: Quat(angle: -s * yaw, axis: [0, 1, 0]) * Quat(angle: .pi / 2, axis: [0, 0, 1]),
                                  detail: 14))
                // An arm from the ring's outer edge back to the ear.
                let from = lens + SIMD3(-sin(yaw), 0, s * cos(yaw)) * r * 0.95
                let to = SIMD3<Float>(c.x - 0.05, lens.y + 0.02, s * H.z * 1.0)
                let d = from - to
                parts.append(Part("arm", .box(corner: 0.03), .rubber, at: (from + to) / 2,
                                  half: [simd_length(d) / 2, 0.035, 0.035],
                                  turn: Quat(angle: atan2(-d.z, d.x), axis: [0, 1, 0]), detail: 1))
            }
            // The bridge between the lenses' inner edges, at the eyes' line just over the nose.
            let inner = abs(lens.z) - r * cos(yaw)
            let bridgeX = c.x + (1 - eye.y * eye.y).squareRoot() * H.x + 0.04
            parts.append(Part("bridge", .box(corner: 0.03), .rubber, at: [bridgeX, lens.y + 0.04, 0],
                              half: [0.04, 0.04, max(0.06, inner + 0.03)], detail: 1))
            return parts
        case 4:
            // Over a cap the band rides wide of its crown and the cups stand out to meet it.
            let capped = wear.isCap
            let wide = capped ? max(crownHalf.z, H.z + 0.08) + 0.25 : H.z + (wear == .beanie ? 0.24 : 0.12)
                + (haired ? hairProud : 0)
            let cupY = c.y - 0.08
            let tall = capped ? crownLift + person.capLift - person.lift + crownHalf.y + 0.18 + 0.08
                : H.y + 0.08 + (haired ? hairProud + 0.06 : 0) + (wear == .beanie ? 0.4 : 0)
            let cupAt = capped ? wide - 0.12 : H.z + 0.07
            let cupHalf: Float = capped ? 0.2 : 0.1
            var parts = [Part("band", .ring(tube: 0.08, arc: .pi), .rubber, at: [c.x, cupY, c.z],
                              half: [tall, 0.08, wide], turn: Quat(angle: .pi / 2, axis: [0, 0, 1]), detail: 24)]
            for s in [Float(-1), 1] {
                parts.append(Part("cup", .cylinder, .rubber, at: [c.x - 0.02, cupY, s * cupAt],
                                  half: [0.3, cupHalf, 0.3], turn: Quat(angle: .pi / 2, axis: [1, 0, 0]), detail: 16))
            }
            return parts
        case 6:
            // Round the forehead: under a cap it shows level just below the cap's band, above the brows; bare it
            // sits over the hair, a little lower in front.
            let covered = wear.coversTop
            let y: Float = covered ? 0.26 / H.y : 0.3
            let out: Float = (haired ? hairProud : 0) + 0.05
            let ring = SIMD2<Float>(H.x, H.z) * (1 - y * y).squareRoot() + out
            return [Part("headband", .ring(tube: 0.1), .hat, at: c + [0, y * H.y, 0],
                         half: [ring.x, 0.1, ring.y], turn: Quat(angle: covered ? 0 : -0.12, axis: [0, 0, 1]), detail: 24)]
        case 7:
            return [Float(-1), 1].map { s in
                Part("earring", .ball, .gold, at: c + [-0.06, -0.38, s * (H.z + 0.06)],
                     half: SIMD3(repeating: 0.075), detail: 8)
            }
        default:
            return []
        }
    }
}
