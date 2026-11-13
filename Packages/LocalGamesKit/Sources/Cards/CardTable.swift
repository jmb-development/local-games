#if os(iOS)
import SwiftUI

// A card table for the turn-based card games: a cloth thrown over a wooden kitchen table, drawn once per size in a
// Canvas (no changing inputs, so a move never redraws it). Cards cannot import AppUI, so the colours come in as a
// style that each game builds from `KitchenPalette` (docs/ART_DIRECTION.md 9, "Card games": a linen table).

/// The colours of a card table. World colours: they stay the same in dark mode, like the 3D scenes.
public struct CardTableStyle: Hashable, Sendable {
    /// The cloth.
    public var cloth: Color
    /// The cloth toward its edges and in its folds.
    public var clothShade: Color
    /// Light from the window on the weave and the creases.
    public var clothLight: Color
    /// The hem's running stitch.
    public var stitch: Color
    /// A gingham check printed on the cloth (drawn at about 10%), or nil.
    public var check: Color?
    /// Tea-towel bands woven across the cloth near its top and bottom hems, or nil.
    public var stripe: Color?
    /// The table under the cloth.
    public var wood: Color
    /// The table's darker end and its grain.
    public var woodShade: Color
    /// Grain lines and plank seams.
    public var grain: Color
    /// The light lip under each seam.
    public var woodLight: Color
    /// The base of every shadow (`Shadow.warm`).
    public var shadow: Color

    /// Creates a style.
    public init(cloth: Color, clothShade: Color, clothLight: Color, stitch: Color, check: Color? = nil,
                stripe: Color? = nil, wood: Color, woodShade: Color, grain: Color, woodLight: Color, shadow: Color) {
        self.cloth = cloth
        self.clothShade = clothShade
        self.clothLight = clothLight
        self.stitch = stitch
        self.check = check
        self.stripe = stripe
        self.wood = wood
        self.woodShade = woodShade
        self.grain = grain
        self.woodLight = woodLight
        self.shadow = shadow
    }
}

/// A wooden kitchen table with a cloth on it, filling its frame: the wood shows as a rim round the cloth, and the
/// cloth casts a soft warm shadow on it. Put the play (piles, plates) on top in a `ZStack` inset by `clothInset`.
///
///     ZStack {
///         CardTableSurface(style: look)
///         piles.padding(CardTableSurface.clothInset + 12)
///     }
public struct CardTableSurface: View {
    /// The colours.
    public let style: CardTableStyle
    /// Corner radius of the table top.
    public let cornerRadius: CGFloat

    /// How far the cloth sits inside the table's edge.
    public static let clothInset: CGFloat = 7

    /// Creates the surface.
    public init(style: CardTableStyle, cornerRadius: CGFloat = 18) {
        self.style = style
        self.cornerRadius = cornerRadius
    }

    /// The view content.
    public var body: some View {
        let inset = CardTableSurface.clothInset
        ZStack {
            CardTableWood(style: style)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            CardTableCloth(style: style, cornerRadius: Swift.max(6, cornerRadius - inset))
                .compositingGroup()
                .shadow(color: style.shadow.opacity(0.38), radius: 5, x: 0, y: 3)
                .padding(inset)
        }
        .accessibilityHidden(true)
    }
}

/// The wooden table top: lengthwise planks with seams and slow grain, a little darker toward the far end.
public struct CardTableWood: View {
    /// The colours.
    public let style: CardTableStyle

    /// Creates the wood.
    public init(style: CardTableStyle) { self.style = style }

    /// The view content.
    public var body: some View {
        let style = self.style
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [style.woodShade, style.wood, style.wood]),
                startPoint: CGPoint(x: size.width * 0.2, y: 0), endPoint: CGPoint(x: size.width * 0.5, y: size.height)))
            let plank: CGFloat = 58
            var top: CGFloat = -14
            var board = 0
            while top < size.height {
                for k in 0..<6 {
                    let y0 = top + 6 + CGFloat(k) * (plank - 12) / 5
                    let phase = Double(board * 6 + k) * 1.41
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y0))
                    var x: CGFloat = 0
                    while x <= size.width + 12 {
                        let wave = sin(Double(x) / 64 + phase) * 1.5 + sin(Double(x) / 21 + phase * 2) * 0.5
                        line.addLine(to: CGPoint(x: x, y: y0 + CGFloat(wave)))
                        x += 12
                    }
                    ctx.stroke(line, with: .color(style.grain.opacity(k % 3 == 0 ? 0.16 : 0.08)),
                               lineWidth: k % 3 == 0 ? 1.2 : 0.7)
                }
                let seam = top + plank
                ctx.fill(Path(CGRect(x: 0, y: seam - 1, width: size.width, height: 1.5)),
                         with: .color(style.grain.opacity(0.42)))
                ctx.fill(Path(CGRect(x: 0, y: seam + 0.5, width: size.width, height: 1)),
                         with: .color(style.woodLight.opacity(0.35)))
                top = seam
                board += 1
            }
        }
        .accessibilityHidden(true)
    }
}

/// A woven cloth: soft window light toward the top left, darker toward the edges, a fine weave, an optional
/// gingham check or tea-towel bands, two fold creases from the drawer and a turned hem with a running stitch.
public struct CardTableCloth: View {
    /// The colours.
    public let style: CardTableStyle
    /// Corner radius of the cloth.
    public let cornerRadius: CGFloat

    /// Creates the cloth.
    public init(style: CardTableStyle, cornerRadius: CGFloat = 12) {
        self.style = style
        self.cornerRadius = cornerRadius
    }

    /// The view content.
    public var body: some View {
        let style = self.style
        let radius = cornerRadius
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            let shape = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
            ctx.fill(shape, with: .radialGradient(
                Gradient(colors: [style.clothLight, style.cloth, style.cloth, style.clothShade]),
                center: CGPoint(x: size.width * 0.38, y: size.height * 0.3), startRadius: 0,
                endRadius: Swift.max(size.width, size.height) * 0.85))
            var cloth = ctx
            cloth.clip(to: shape)

            // Gingham: bands both ways; where they cross, the check doubles up, as in the real weave.
            if let check = style.check {
                let cell: CGFloat = 22
                var bands = Path()
                var x: CGFloat = 0
                while x < size.width { bands.addRect(CGRect(x: x, y: 0, width: cell / 2, height: size.height)); x += cell }
                cloth.fill(bands, with: .color(check.opacity(0.09)))
                var rows = Path()
                var y: CGFloat = 0
                while y < size.height { rows.addRect(CGRect(x: 0, y: y, width: size.width, height: cell / 2)); y += cell }
                cloth.fill(rows, with: .color(check.opacity(0.09)))
            }

            // The weave: fine threads both ways.
            var warp = Path()
            var tx: CGFloat = 1.5
            while tx < size.width { warp.addRect(CGRect(x: tx, y: 0, width: 0.6, height: size.height)); tx += 3 }
            cloth.fill(warp, with: .color(style.clothLight.opacity(0.22)))
            var weft = Path()
            var ty: CGFloat = 0
            while ty < size.height { weft.addRect(CGRect(x: 0, y: ty, width: size.width, height: 0.6)); ty += 3 }
            cloth.fill(weft, with: .color(style.clothShade.opacity(0.16)))

            // Tea-towel bands: two thin stripes inside each hem along the top and bottom.
            if let stripe = style.stripe {
                for y0 in [CGFloat(20), size.height - 33] {
                    for k in 0..<2 {
                        cloth.fill(Path(CGRect(x: 0, y: y0 + CGFloat(k) * 10, width: size.width, height: 3)),
                                   with: .color(stripe.opacity(0.5)))
                    }
                }
            }

            // Fold creases: a lit ridge with a soft shadow beside it, across and down the middle.
            let midX = (size.width / 2).rounded(), midY = (size.height * 0.5).rounded()
            cloth.fill(Path(CGRect(x: midX - 0.5, y: 0, width: 1, height: size.height)),
                       with: .color(style.clothLight.opacity(0.55)))
            cloth.fill(Path(CGRect(x: midX + 0.5, y: 0, width: 3, height: size.height)),
                       with: .color(style.clothShade.opacity(0.18)))
            cloth.fill(Path(CGRect(x: 0, y: midY - 0.5, width: size.width, height: 1)),
                       with: .color(style.clothLight.opacity(0.55)))
            cloth.fill(Path(CGRect(x: 0, y: midY + 0.5, width: size.width, height: 3)),
                       with: .color(style.clothShade.opacity(0.18)))

            // The hem: a turned-over band and a running stitch.
            cloth.stroke(shape, with: .color(style.clothShade.opacity(0.5)), lineWidth: 10)
            let hem = Path(roundedRect: rect.insetBy(dx: 8, dy: 8), cornerRadius: Swift.max(4, radius - 8),
                           style: .continuous)
            cloth.stroke(hem, with: .color(style.stitch.opacity(0.6)),
                         style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [5, 4]))
        }
        .accessibilityHidden(true)
    }
}
#endif
