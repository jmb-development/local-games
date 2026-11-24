import Foundation
#if canImport(simd)
import simd
#endif

/// The slots a later cosmetics system fills: one hat in the headwear slot and one held item in a hand, worn over a
/// person (`ToyFigure.models(_:person:cosmetics:)`, `ToyFigureLook.figure(...look:cosmetics:)`). Both are parts of
/// meshes the figure already draws (the hat on the head's, the item on that forearm's), so a figure with them is
/// still twelve draws in one material. Only the shapes are here: which hats exist, who has earned what and how it is
/// sent are for the cosmetics system to decide. Nothing in a game reads a cosmetic: it never changes a pose, a
/// reach or a hitbox.
extension ToyFigure {
    /// A figure's cosmetics. `none` is every figure today.
    public struct Cosmetics: Hashable, Sendable {
        public var hat: Hat?
        public var held: Held?

        public init(hat: Hat? = nil, held: Held? = nil) {
            self.hat = hat
            self.held = held
        }

        public static let none = Cosmetics()

        /// Names the cosmetics in the mesh caches ("" for none, so the cache keys of today are unchanged).
        public var key: String {
            guard hat != nil || held != nil else { return "" }
            return "-hat\(hat?.key ?? "none")-held\(held?.key ?? "none")"
        }
    }

    /// Which colours a cosmetic is painted in: the team's (paint and deep, so the team still shows on the head),
    /// the person's own hat colours, cream, or gold.
    public enum CosmeticTint: String, Hashable, Sendable, CaseIterable {
        case team, own, cream, gold

        /// The main and the trim swatch.
        var swatches: (main: Swatch, trim: Swatch) {
            switch self {
            case .team: return (.paint, .deep)
            case .own: return (.hat, .hatDeep)
            case .cream: return (.cream, .hatDeep)
            case .gold: return (.gold, .gold)
            }
        }
    }

    /// A hat in the headwear slot (`Headwear.cosmetic`). In a team game the team cap stays on unless the hat says
    /// it goes over it (`overTeamCap`; a team-tinted hat keeps the team on the head).
    public struct Hat: Hashable, Sendable {
        public enum Shape: String, Hashable, Sendable, CaseIterable {
            /// A soft round crown and a wide brim sloping down all round.
            case bucket
            /// A band round the head with a peak: the top of the head and its hair show.
            case visor
            /// A soft, flat, round cap tipped to one side, with a stalk.
            case beret
        }

        public var shape: Shape
        public var tint: CosmeticTint
        public var overTeamCap: Bool

        public init(_ shape: Shape, tint: CosmeticTint = .own, overTeamCap: Bool = false) {
            self.shape = shape
            self.tint = tint
            self.overTeamCap = overTeamCap
        }

        /// Whether it covers the top of the head (the hair then shows only below it).
        public var coversTop: Bool { shape != .visor }

        public var key: String { "\(shape.rawValue)-\(tint.rawValue)-\(overTeamCap ? 1 : 0)" }
    }

    /// A held item in one hand, on that forearm's mesh (shown with the bare hand; a hand in the oven mitt holds
    /// nothing else).
    public struct Held: Hashable, Sendable {
        public enum Shape: String, Hashable, Sendable, CaseIterable {
            /// A little flag on a stick, held up.
            case pennant
            /// A small gold cup held in front.
            case trophy
        }

        public var shape: Shape
        public var tint: CosmeticTint
        public var side: Side

        public init(_ shape: Shape, tint: CosmeticTint = .team, side: Side = .right) {
            self.shape = shape
            self.tint = tint
            self.side = side
        }

        public var key: String { "\(shape.rawValue)-\(tint.rawValue)-\(side == .left ? "L" : "R")" }
    }

    /// A cosmetic hat's parts on `person`'s head (middle `c`), sized to the head so it sits on every head shape and
    /// height.
    static func hatParts(_ hat: Hat, person: Person, centre c: SIMD3<Float>) -> [Part] {
        let H = person.headHalf
        let (main, trim) = hat.tint.swatches
        let hair: Float = person.hair == 0 ? 0 : hairProudUnderHat
        switch hat.shape {
        case .bucket:
            let crown = SIMD3<Float>(H.x + 0.1 + hair, 0.62, H.z + 0.1 + hair)
            return [Part("hatCrown", .ball, main, at: c + [0, H.y * 0.5, 0], half: crown, detail: 20),
                    Part("hatBand", .ring(tube: 0.08), trim, at: c + [0, H.y * 0.3, 0],
                         half: [crown.x * 0.96, 0.08, crown.z * 0.96], detail: 24),
                    Part("hatBrim", .ball, main, at: c + [0, H.y * 0.22, 0],
                         half: [H.x + 0.5, 0.07, H.z + 0.5], detail: 24)]
        case .visor:
            let ring = SIMD2<Float>(H.x, H.z) * 0.93 + 0.07 + hair
            return [Part("visorBand", .ring(tube: 0.11), main, at: c + [0, H.y * 0.36, 0],
                         half: [ring.x, 0.11, ring.y], detail: 24),
                    Part("visorPeak", .box(corner: brimSize.y * 0.45), trim,
                         at: c + [ring.x + brimSize.x * 0.38, H.y * 0.36 + 0.02, 0],
                         half: [brimSize.x * 0.45, brimSize.y / 2, brimSize.z * 0.48],
                         turn: Quat(angle: -brimDip * 1.5, axis: [0, 0, 1]), detail: 2)]
        case .beret:
            let tip = Quat(angle: 0.22, axis: [1, 0, 0])
            return [Part("beret", .ball, main, at: c + [-0.05, H.y * 0.78, 0.12],
                         half: [H.x + 0.18, 0.3, H.z + 0.22], turn: tip, detail: 20),
                    Part("beretBand", .ring(tube: 0.06), trim, at: c + [-0.02, H.y * 0.62, 0.05],
                         half: [H.x * 0.82, 0.06, H.z * 0.82], turn: tip, detail: 20),
                    Part("stalk", .cylinder, trim, at: c + [-0.05, H.y * 0.78 + 0.34, 0.2],
                         half: [0.05, 0.08, 0.05], turn: tip, detail: 8)]
        }
    }

    /// A held item's parts in its forearm's frame (the hand's middle at `foreArm` down it, the palm toward +X).
    static func heldParts(_ held: Held) -> [Part] {
        let (main, trim) = held.tint.swatches
        let hand = SIMD3<Float>(0.02, -foreArm, 0)
        switch held.shape {
        case .pennant:
            // A stick through the fist, held up and forward, and a flag near its top.
            let up = simd_normalize(SIMD3<Float>(0.45, 1, 0))
            let length: Float = 2.2
            let stick = hand + up * (length / 2 - 0.35)
            let turn = pointing(up)
            let top = hand + up * (length - 0.45)
            return [Part("stick", .cylinder, .hatDeep, at: stick, half: [0.06, length / 2, 0.06], turn: turn, detail: 8),
                    Part("flag", .box(corner: 0.03), main, at: top + [0.32, -0.1, 0],
                         half: [0.36, 0.24, 0.035], turn: turn * Quat(angle: -.pi / 2 + 0.45, axis: [0, 0, 1]),
                         detail: 1),
                    Part("knob", .ball, trim, at: hand + up * (length - 0.35), half: SIMD3(repeating: 0.09), detail: 8)]
        case .trophy:
            // A small cup on a stem, held in front of the palm.
            let at = hand + [0.42, 0.1, 0]
            return [Part("cup", .ball, .gold, at: at + [0, 0.28, 0], half: [0.24, 0.26, 0.24], detail: 12),
                    Part("stem", .cylinder, .gold, at: at, half: [0.07, 0.14, 0.07], detail: 8),
                    Part("foot", .cylinder, trim, at: at + [0, -0.16, 0], half: [0.17, 0.05, 0.17], detail: 12)]
        }
    }

    #if DEBUG
    /// Placeholder cosmetics for judging the slots by eye (`-LGDebugScreen lineup` with `-LGDebugCosmetics`):
    /// every hat shape in each tint, and the held items. Not a catalogue; the cosmetics system will own that.
    public static let debugCosmetics: [Cosmetics] = [
        Cosmetics(hat: Hat(.bucket, tint: .own)),
        Cosmetics(hat: Hat(.visor, tint: .team, overTeamCap: true), held: Held(.pennant)),
        Cosmetics(hat: Hat(.beret, tint: .cream)),
        Cosmetics(hat: Hat(.bucket, tint: .team, overTeamCap: true), held: Held(.trophy, tint: .gold)),
        Cosmetics(hat: Hat(.beret, tint: .own, overTeamCap: true)),
        Cosmetics(held: Held(.pennant, tint: .own, side: .left)),
        Cosmetics(hat: Hat(.visor, tint: .own)),
        Cosmetics(hat: Hat(.bucket, tint: .cream, overTeamCap: true)),
    ]
    #endif
}
