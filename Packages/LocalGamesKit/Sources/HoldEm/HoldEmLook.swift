#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

// MARK: - Warm Kitchen poker table
//
// A home game, not a casino: a green woven cloth thrown over a wooden kitchen table (plank seams and grain, a
// stitched hem and the fold creases of a cloth kept in a drawer), glazed ceramic chips that stack and settle, and
// cream crockery panels for every seat and readout. Every colour comes from `KitchenPalette` / `AppTheme`; the
// cloth and the wood are world colours, so they stay the same in dark mode (the shell around them goes dark).
// Everything here is drawn once per size (Canvas with no changing inputs), so a bet or a turn never redraws it.

enum HoldEmLook {
    /// The cloth: the art direction's one card-table exception, deep green, here as woven cotton.
    static let cloth = KitchenPalette.felt
    /// The cloth toward its edges and in its folds.
    static let clothShade = KitchenPalette.felt.mixed(with: KitchenPalette.contact, amount: 0.32)
    /// Light catching the weave and the creases.
    static let clothLight = KitchenPalette.felt.mixed(with: KitchenPalette.linen, amount: 0.22)
    /// The hem's stitching.
    static let stitch = KitchenPalette.linen
    /// The table under the cloth.
    static let wood = KitchenPalette.woodLight
    static let woodShade = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.55)
    static let grain = KitchenPalette.woodDark

    /// The glaze of a chip of `value` (`HoldEmPresentation.chipValues`): muted glazes, never a player colour.
    static func chipGlaze(_ value: Int) -> HexColor {
        switch value {
        case 1000...: return KitchenPalette.glazes[0]          // butter
        case 100...: return KitchenPalette.glazes[1]           // duck blue
        case 25...: return KitchenPalette.terracottaPot        // terracotta
        case 5...: return KitchenPalette.glazes[2]             // rose
        default: return KitchenPalette.ceramic                 // cream
        }
    }

    /// The fired clay edge under a glaze.
    static func chipEdge(_ value: Int) -> HexColor { chipGlaze(value).mixed(with: KitchenPalette.contact, amount: 0.38) }
}

// MARK: - Table and cloth

/// The wooden kitchen table: lengthwise planks with seams and gentle grain.
struct KitchenTableTop: View {
    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [HoldEmLook.wood.color, HoldEmLook.wood.mixed(with: HoldEmLook.woodShade, amount: 0.5).color]),
                startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: size.width * 0.3, y: size.height)))
            let plank: CGFloat = 64
            var top: CGFloat = -18
            var board = 0
            while top < size.height {
                // Grain: a few long, slow waves per plank, each board a little different.
                for k in 0..<7 {
                    let y0 = top + 6 + CGFloat(k) * (plank - 12) / 6
                    let phase = Double(board * 7 + k) * 1.37
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y0))
                    var x: CGFloat = 0
                    while x <= size.width + 12 {
                        let wave = sin(Double(x) / 70 + phase) * 1.6 + sin(Double(x) / 23 + phase * 2) * 0.5
                        line.addLine(to: CGPoint(x: x, y: y0 + CGFloat(wave)))
                        x += 12
                    }
                    ctx.stroke(line, with: .color(HoldEmLook.grain.color.opacity(k % 3 == 0 ? 0.16 : 0.09)), lineWidth: k % 3 == 0 ? 1.2 : 0.7)
                }
                // The seam to the next board: a dark gap with a light lip under it.
                let seam = top + plank
                ctx.fill(Path(CGRect(x: 0, y: seam - 1, width: size.width, height: 1.5)),
                         with: .color(HoldEmLook.grain.color.opacity(0.45)))
                ctx.fill(Path(CGRect(x: 0, y: seam + 0.5, width: size.width, height: 1)),
                         with: .color(KitchenPalette.woodRaw.color.opacity(0.35)))
                top = seam
                board += 1
            }
        }
        .accessibilityHidden(true)
    }
}

/// A woven cotton cloth: a soft rectangle (not a casino oval), its weave, a stitched hem, two fold creases and
/// a little light from the window on its middle.
struct TableCloth: View {
    var cornerRadius: CGFloat = 18

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            let shape = Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
            ctx.fill(shape, with: .radialGradient(
                Gradient(colors: [HoldEmLook.cloth.mixed(with: HoldEmLook.clothLight, amount: 0.35).color,
                                  HoldEmLook.cloth.color, HoldEmLook.clothShade.color]),
                center: CGPoint(x: size.width * 0.45, y: size.height * 0.42), startRadius: 0,
                endRadius: max(size.width, size.height) * 0.75))
            var weave = ctx
            weave.clip(to: shape)
            // The weave: fine threads both ways.
            var threads = Path()
            var x: CGFloat = 1.5
            while x < size.width { threads.addRect(CGRect(x: x, y: 0, width: 0.6, height: size.height)); x += 3 }
            weave.fill(threads, with: .color(HoldEmLook.clothLight.color.opacity(0.10)))
            var weft = Path()
            var y: CGFloat = 0
            while y < size.height { weft.addRect(CGRect(x: 0, y: y, width: size.width, height: 0.6)); y += 3 }
            weave.fill(weft, with: .color(HoldEmLook.clothShade.color.opacity(0.14)))
            // Fold creases: a lit ridge with a soft shadow beside it, across and down the middle.
            let midX = size.width / 2, midY = size.height / 2
            weave.fill(Path(CGRect(x: midX - 0.5, y: 0, width: 1, height: size.height)),
                       with: .color(HoldEmLook.clothLight.color.opacity(0.22)))
            weave.fill(Path(CGRect(x: midX + 0.5, y: 0, width: 2.5, height: size.height)),
                       with: .color(HoldEmLook.clothShade.color.opacity(0.18)))
            weave.fill(Path(CGRect(x: 0, y: midY - 0.5, width: size.width, height: 1)),
                       with: .color(HoldEmLook.clothLight.color.opacity(0.22)))
            weave.fill(Path(CGRect(x: 0, y: midY + 0.5, width: size.width, height: 2.5)),
                       with: .color(HoldEmLook.clothShade.color.opacity(0.18)))
            // The hem: a darker turned-over band and a running stitch.
            weave.stroke(shape, with: .color(HoldEmLook.clothShade.color.opacity(0.55)), lineWidth: 10)
            let hem = Path(roundedRect: rect.insetBy(dx: 8, dy: 8), cornerRadius: max(4, cornerRadius - 8), style: .continuous)
            weave.stroke(hem, with: .color(HoldEmLook.stitch.color.opacity(0.42)),
                         style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [5, 4]))
        }
        .accessibilityHidden(true)
    }
}

/// An empty place on the cloth for a community card still to come.
struct ClothCardSlot: View {
    let size: CardSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
        shape
            .fill(HoldEmLook.clothShade.color.opacity(0.45))
            .overlay {
                shape.strokeBorder(HoldEmLook.stitch.color.opacity(0.35),
                                   style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
            .frame(width: size.width, height: size.height)
            .accessibilityHidden(true)
    }
}

// MARK: - Chips

/// A short stack of glazed ceramic chips seen from the player's side: fired-clay edges with cream inlay dashes,
/// a glossy top and a warm contact shadow. `HoldEmPresentation.chipStack` decides how many and which glazes.
struct ChipStackView: View {
    let amount: Int
    /// Diameter of one chip.
    var width: CGFloat = 20

    static func height(chips: Int, width: CGFloat) -> CGFloat {
        width * 0.42 + width * 0.17 * CGFloat(max(1, chips)) + 3
    }

    var body: some View {
        let chips = HoldEmPresentation.chipStack(amount)
        let w = width
        Canvas { ctx, size in
            let face = w * 0.42, thick = w * 0.17
            let left = (size.width - w) / 2
            let floor = size.height - 3 - face / 2
            // Contact shadow on the cloth.
            var shadow = ctx
            shadow.addFilter(.blur(radius: 1.5))
            shadow.fill(Path(ellipseIn: CGRect(x: left - 1, y: floor - face / 2 + 2, width: w + 2, height: face)),
                        with: .color(AppTheme.Shadow.warm.opacity(0.45)))
            for (i, value) in chips.enumerated() {
                let topY = floor - thick * CGFloat(i + 1)
                let bottomY = topY + thick
                let glaze = HoldEmLook.chipGlaze(value), edge = HoldEmLook.chipEdge(value)
                // The edge: bottom half-ellipse, the side band, then the top face over it.
                var side = Path()
                side.addRect(CGRect(x: left, y: topY, width: w, height: thick))
                side.addEllipse(in: CGRect(x: left, y: bottomY - face / 2, width: w, height: face))
                ctx.fill(side, with: .color(edge.color))
                // Inlay dashes round the edge.
                for k in 0..<3 {
                    let dx = left + w * (0.18 + 0.29 * CGFloat(k))
                    ctx.fill(Path(CGRect(x: dx, y: topY + face * 0.5 + 0.5, width: w * 0.1, height: thick - 1)),
                             with: .color(KitchenPalette.chalk.color.opacity(0.75)))
                }
                let top = CGRect(x: left, y: topY - face / 2, width: w, height: face)
                ctx.fill(Path(ellipseIn: top), with: .color(glaze.color))
                ctx.stroke(Path(ellipseIn: top.insetBy(dx: w * 0.17, dy: face * 0.17)),
                           with: .color(KitchenPalette.chalk.color.opacity(0.7)), lineWidth: max(0.8, w * 0.05))
                // Glaze gloss on the far half of the face.
                var gloss = ctx
                gloss.clip(to: Path(ellipseIn: top))
                gloss.fill(Path(CGRect(x: top.minX, y: top.minY, width: top.width, height: top.height * 0.45)),
                           with: .color(.white.opacity(0.32)))
            }
        }
        .frame(width: w + 4, height: Self.height(chips: chips.count, width: w))
        .accessibilityHidden(true)
    }
}

/// Chips in front of a seat: the stack and its amount on a small cream tag. Winnings show on a sage tag.
struct BetChip: View {
    let amount: Int
    var isWinnings = false

    var body: some View {
        HStack(spacing: 3) {
            ChipStackView(amount: amount, width: 16)
            Text(isWinnings ? "+\(amount)" : "\(amount)")
                .font(.caption.weight(.heavy))
                .fontDesign(.rounded)
                .monospacedDigit()
                .lineLimit(1)
                .contentTransition(.numericText(value: Double(amount)))
                .foregroundStyle(isWinnings ? AppTheme.Label.onSage : AppTheme.Ink.primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(isWinnings ? AppTheme.Accent.sage : AppTheme.Surface.card, in: .capsule)
                .overlay { Capsule().strokeBorder(AppTheme.Line.hairline, lineWidth: isWinnings ? 0 : AppTheme.Stroke.hairline) }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(isWinnings ? "Won \(amount)" : "Bet \(amount)"))
    }
}

// MARK: - Seat markers

/// The small "SB" / "BB" tag on a seat: oat for the small blind, ink for the big blind (never a player colour).
struct BlindTag: View {
    let isBig: Bool

    var body: some View {
        Text(isBig ? "BB" : "SB")
            .font(.caption2.weight(.heavy))
            .fontDesign(.rounded)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(isBig ? AppTheme.Surface.card : AppTheme.Ink.primary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(isBig ? AppTheme.Ink.primary : AppTheme.Surface.oat, in: .capsule)
            .overlay { Capsule().strokeBorder(AppTheme.Line.hairline, lineWidth: isBig ? 0 : AppTheme.Stroke.hairline) }
            .accessibilityLabel(Text(isBig ? "Big blind" : "Small blind"))
    }
}

/// The dealer button: a chalk-white disc with an ink "D", sitting on the cloth.
struct DealerButton: View {
    var body: some View {
        Text("D")
            .font(.caption2.weight(.heavy))
            .fontDesign(.rounded)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(AppTheme.Ink.onFill)
            .frame(minWidth: 20, minHeight: 20)
            .background(KitchenPalette.chalk.color, in: .circle)
            .glazeFinish(Circle())
            .overlay { Circle().strokeBorder(AppTheme.Shadow.warm.opacity(0.3), lineWidth: 1) }
            .elevation(.contact)
            .accessibilityLabel(Text("Dealer"))
    }
}

// MARK: - Status line

/// The one-line "whose turn" status on solid crockery: cream with ink normally, painted in my deep colour on my
/// turn (with a bounce of its symbol and a light tap).
struct TableTurnLine: View {
    let text: String
    let isMyTurn: Bool
    let tint: Color
    let systemImage: String?

    @Environment(\.self) private var environment

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: systemImage ?? (isMyTurn ? "hand.point.down.fill" : "hourglass"))
                .symbolEffect(.bounce, value: isMyTurn)
                .contentTransition(.symbolEffect(.replace))
            SwapText(text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(isMyTurn ? Color.readableLabel(on: tint, in: environment) : AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .frame(minHeight: 40)
        .hudSolid(in: Capsule(), tint: isMyTurn ? tint : nil)
        .animation(AppTheme.Motion.state, value: isMyTurn)
        .sensoryFeedback(.impact(weight: .light), trigger: isMyTurn) { _, new in new }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// A round crockery icon button for the header (44 pt hit target).
struct TableIconLabel: View {
    let systemImage: String
    var tint: Color = AppTheme.Ink.primary

    var body: some View {
        Image(systemName: systemImage)
            .font(.body.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 40, height: 40)
            .hudSolid(in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(.circle)
    }
}
#endif
