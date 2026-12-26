import Foundation
import GameCore
#if canImport(simd)
import simd
#endif

/// The tiny people: the characters of the kitchen games as small people in real clothes, who will take over from the
/// toy person (`ToyFigure`) in every game. A big head with a face that reads at phone size, a shirt with the player's
/// mark, jeans and sneakers, on a body that bends.
///
/// Platform-free, like the toy person: its proportions, poses (`TinyPerson+Pose`), triangles (`TinyPerson+Body`,
/// `+Head`, `+Hair`) and its painted texture (`TinyPaint`) are worked out and checked on Linux. `TinyPersonLook` (AppUI)
/// only hands them to RealityKit.
///
/// The figure stands on y = 0 and faces +X (its right is +Z), a little under 6 units to the top of its hair, the toy
/// person's height, so a game's people-to-table scale carries over. It is two meshes in one material: the body, whose
/// every vertex follows one or two of the `Bone`s so elbows and knees bend smoothly, and the head with everything on
/// it, which only turns.
///
/// Who it is comes from the same `AvatarLook` as ever: every option a saved character can have is drawn here in the new
/// style, and nothing in the look changed.
public enum TinyPerson {
    typealias P = SIMD3<Float>
    typealias F = TinyField

    // MARK: Proportions (the figure's own units)

    public static let hipY: Float = 1.66
    public static let hipHalf: Float = 0.36
    public static let thigh: Float = 0.64
    public static let shin: Float = 0.62
    public static let ankleY: Float = 0.40
    /// The shoulder joints above the hips and out to each side, and the arm: shoulder to elbow, elbow to the hand.
    public static let shoulderUp: Float = 1.10
    public static let shoulderHalf: Float = 0.60
    public static let upperArm: Float = 0.72
    public static let foreArm: Float = 0.74
    /// The neck joint above the hips (the head turns about it) and the head's middle above that.
    public static let neckUp: Float = 1.30
    public static let headUp: Float = 1.09

    // MARK: Bones

    /// What moves the figure. Arms and legs hang down their bone's -Y, everything faces its +X.
    public enum Bone: Int, CaseIterable, Sendable {
        case hips, chest, head, upperLeft, foreLeft, upperRight, foreRight
        case thighLeft, shinLeft, thighRight, shinRight, footLeft, footRight

        public var name: String { "\(self)" }

        static func upper(_ s: ToyFigure.Side) -> Bone { s == .left ? .upperLeft : .upperRight }
        static func fore(_ s: ToyFigure.Side) -> Bone { s == .left ? .foreLeft : .foreRight }
        static func thigh(_ s: ToyFigure.Side) -> Bone { s == .left ? .thighLeft : .thighRight }
        static func shin(_ s: ToyFigure.Side) -> Bone { s == .left ? .shinLeft : .shinRight }
        static func foot(_ s: ToyFigure.Side) -> Bone { s == .left ? .footLeft : .footRight }
    }

    // MARK: The person

    /// The parts of a look that shape the figure (its colours and its painted face are the texture's).
    public struct Person: Hashable, Sendable {
        public var look: AvatarLook
        /// What the games add: the team's cap instead of their own hat, a cream band round the shirt (a team's cue
        /// that is not colour), and the player's mark on the chest (`PlayerTint`'s index; nil for none).
        public var teamCap: Bool
        public var band: Bool
        public var mark: Int?
        /// Sitting in a kart or a tub: no legs, which nobody would see.
        public var isSeated: Bool

        public init(_ look: AvatarLook, teamCap: Bool = false, band: Bool = false, mark: Int? = nil, isSeated: Bool = false) {
            self.look = look
            self.teamCap = teamCap
            self.band = band
            self.mark = mark
            self.isSeated = isSeated
        }

        /// Names everything the meshes show.
        public var key: String {
            "h\(look.head)-r\(look.hair)-c\(look.cutIndex)-x\(look.extra)-e\(look.eyes == 5 ? 1 : 0)-f\(look.facialHair)"
                + "-b\(look.build)-p\(look.shape)-t\(look.height)-u\(look.undershirt > 0 ? 1 : 0)-s\(look.socks > 0 ? 1 : 0)"
                + "-\(teamCap ? "cap" : "own")\(band ? "-band" : "")-m\(mark.map(String.init) ?? "none")\(isSeated ? "-seated" : "")"
        }

        /// How much broader (or slimmer) the body and limbs are than an average build.
        var girth: Float { [1, 0.92, 1.13][min(look.build, 2)] }
        /// How far the head and collar are above (below) a middle height.
        var lift: Float { [0, -0.13, 0.14][min(look.height, 2)] }

        /// The head's half-sizes (ahead, up, across).
        var headHalf: SIMD3<Float> {
            switch look.head {
            case 1: return [1.08, 1.06, 1.18]
            case 2: return [1.04, 1.20, 1.06]
            case 3: return [1.10, 1.02, 1.27]
            default: return [1.10, 1.10, 1.16]
            }
        }
        var isSquare: Bool { look.head == 1 }

        /// The head's skin as a field about its middle: a skull and a fuller, lower face.
        func skull(_ p: SIMD3<Float>) -> Float {
            let H = headHalf
            var d = TinyField.join(TinyField.ellipsoid(p, [0, 0.10, 0], H * SIMD3(1, 0.94, 1)),
                                   TinyField.ellipsoid(p, [0.07, -0.34, 0], H * SIMD3(0.93, 0.70, look.head == 2 ? 0.90 : 0.96)),
                                   0.40)
            if isSquare { d = d * 0.45 + 0.55 * TinyField.box(p, [0, -0.04, 0], H * SIMD3(0.96, 0.95, 0.95), corner: 0.62) }
            return d
        }

        /// What is on the head.
        enum Hat: Equatable { case none, teamCap, cap, beanie, crown }
        var hat: Hat {
            if teamCap { return .teamCap }
            switch look.hair {
            case 7: return .cap
            case 8: return .beanie
            default: return look.extra == 5 ? .crown : .none
            }
        }
    }

    /// How finely a figure is cut: `close` for the avatar maker and a batter filling the screen, `game` for people a few
    /// hundred points tall or less.
    public enum Detail: String, Sendable, CaseIterable {
        case close, game
        func callAsFunction(_ close: Int, _ game: Int) -> Int { self == .close ? close : game }
    }

    // MARK: Colours

    /// The figure's colours, one cell each of its texture (`TinyPaint`).
    public enum Swatch: Int, CaseIterable, Sendable {
        /// The shirt, and its collar and hems.
        case shirt, trim
        case skin, hair
        /// Close-cropped hair: between the hair's colour and the skin's.
        case buzz
        case trousers
        /// The mark on the chest, the team's band.
        case cream
        case sock, shoe, sole
        /// An undershirt's sleeves.
        case under
        case hat, hatTrim
        /// Glasses, shades, headphones.
        case dark
        case gold
        case spare
    }
}
