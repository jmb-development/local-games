#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// MARK: - Warm Kitchen memory table
//
// The cards are thick glazed tiles laid out on a linen tea towel, which is spread on a wooden kitchen table. Face
// down they show a pressed blue-and-chalk tile pattern (a muted glaze, never a player colour); face up they are
// cream card stock with the picture. Every tile has a visible lip (its thickness), sits on a soft warm contact
// shadow, lifts while it turns and settles with one small overshoot (`AppTheme.Motion.setDown`).
// The table is a world object: its colours come from `KitchenPalette` and stay the same in dark mode, like the 3D
// scenes (the shell around it goes dark). Everything here is drawn once per size.

enum MemoryLook {
    /// The face-down glaze: a soft delft blue, darkened a touch so the chalk pattern reads.
    static let backGlaze = KitchenPalette.glazes[1].mixed(with: KitchenPalette.contact, amount: 0.24)
    /// The same glaze where it pools toward the tile's lower edge.
    static let backGlazeDeep = backGlaze.mixed(with: KitchenPalette.contact, amount: 0.16)
    /// The pressed pattern on the back.
    static let pattern = KitchenPalette.chalk
    /// The picture side.
    static let face = KitchenPalette.cardStock
    /// The tile's fired body, seen as its lip and as its edge while it turns.
    static let body = KitchenPalette.stoneware.mixed(with: KitchenPalette.contact, amount: 0.22)
    static let bodyDeep = KitchenPalette.stoneware.mixed(with: KitchenPalette.contact, amount: 0.42)
    /// The tea towel.
    static let towel = KitchenPalette.linen
    static let towelShade = KitchenPalette.linen.mixed(with: KitchenPalette.woodRaw, amount: 0.35)
    /// The towel's woven stripes (terracotta, low contrast, only near the hems).
    static let stripe = KitchenPalette.terracottaPot
    /// The table.
    static let wood = KitchenPalette.woodLight
    static let woodShade = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.5)
    static let grain = KitchenPalette.woodDark
    /// Fixed ink for anything printed on the table (the table does not follow dark mode).
    static let ink = AppTheme.Ink.onFill

    /// The corner radius of a tile of `side` points: `Radius.tiny` to `Radius.small`, scaled to the tile.
    static func corner(side: CGFloat) -> CGFloat {
        min(AppTheme.Radius.small, max(AppTheme.Radius.tiny, side * 0.15))
    }

    /// The picture colour: a stable deep palette colour per picture (the same on every phone). Yellow is skipped,
    /// it is too faint on cream.
    static func pictureColor(_ symbol: String) -> Color {
        let palette = [0, 1, 2, 4, 5, 6, 7]
        let hash = symbol.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Color(paletteIndex: palette[hash % palette.count], shade: .deep)
    }
}

// MARK: - Table

/// The wooden table and the linen tea towel the tiles lie on. `inset` is how far the towel's edge sits inside the
/// view (the wood shows around it).
struct MemoryTableTop: View {
    var inset: CGFloat = 6
    /// Draw the wood (an iPad draws it across the whole space and the towel separately, round the grid).
    var wood = true
    /// Draw the towel.
    var towel = true

    var body: some View {
        let towelShape = RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
        ZStack {
            if wood {
                MemoryWood()
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
            }
            if towel {
                MemoryTowel()
                    .clipShape(towelShape)
                    .compositingGroup()
                    .shadow(color: AppTheme.Shadow.warm.opacity(0.35), radius: 3, y: 2)
                    .padding(inset)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Planks running across, with slow grain and seams.
private struct MemoryWood: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [MemoryLook.wood.color, MemoryLook.woodShade.color]),
                startPoint: .zero, endPoint: CGPoint(x: size.width * 0.35, y: size.height)))
            let plank: CGFloat = 58
            var top: CGFloat = -14
            var board = 0
            while top < size.height {
                for k in 0..<6 {
                    let y0 = top + 6 + CGFloat(k) * (plank - 12) / 5
                    let phase = Double(board * 6 + k) * 1.21
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y0))
                    var x: CGFloat = 0
                    while x <= size.width + 12 {
                        let wave = sin(Double(x) / 64 + phase) * 1.4 + sin(Double(x) / 21 + phase * 2) * 0.4
                        line.addLine(to: CGPoint(x: x, y: y0 + CGFloat(wave)))
                        x += 12
                    }
                    ctx.stroke(line, with: .color(MemoryLook.grain.color.opacity(k % 3 == 0 ? 0.15 : 0.08)),
                               lineWidth: k % 3 == 0 ? 1.1 : 0.7)
                }
                let seam = top + plank
                ctx.fill(Path(CGRect(x: 0, y: seam - 1, width: size.width, height: 1.5)),
                         with: .color(MemoryLook.grain.color.opacity(0.4)))
                ctx.fill(Path(CGRect(x: 0, y: seam + 0.5, width: size.width, height: 1)),
                         with: .color(KitchenPalette.woodRaw.color.opacity(0.3)))
                top = seam
                board += 1
            }
        }
    }
}

/// A linen tea towel: its weave, a soft light from the window, and two woven terracotta stripes near each hem.
private struct MemoryTowel: View {
    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .radialGradient(
                Gradient(colors: [MemoryLook.towel.mixed(with: KitchenPalette.chalk, amount: 0.45).color,
                                  MemoryLook.towel.color, MemoryLook.towelShade.color]),
                center: CGPoint(x: size.width * 0.42, y: size.height * 0.38), startRadius: 0,
                endRadius: max(size.width, size.height) * 0.8))
            // The weave: fine threads both ways.
            var warp = Path()
            var x: CGFloat = 1
            while x < size.width { warp.addRect(CGRect(x: x, y: 0, width: 0.6, height: size.height)); x += 3 }
            ctx.fill(warp, with: .color(MemoryLook.towelShade.color.opacity(0.18)))
            var weft = Path()
            var y: CGFloat = 0
            while y < size.height { weft.addRect(CGRect(x: 0, y: y, width: size.width, height: 0.6)); y += 3 }
            ctx.fill(weft, with: .color(KitchenPalette.chalk.color.opacity(0.35)))
            // Stripes near the top and bottom hems: two 3 pt bands, 7 pt apart, at half strength.
            let band = MemoryLook.stripe.color.opacity(0.32)
            for top in [CGFloat(9), size.height - 22] {
                ctx.fill(Path(CGRect(x: 0, y: top, width: size.width, height: 3)), with: .color(band))
                ctx.fill(Path(CGRect(x: 0, y: top + 10, width: size.width, height: 3)), with: .color(band))
            }
            // The hem: a slightly darker turned-over edge.
            ctx.stroke(Path(rect.insetBy(dx: 1.5, dy: 1.5)), with: .color(MemoryLook.towelShade.color.opacity(0.7)),
                       lineWidth: 3)
        }
    }
}

// MARK: - Tile surfaces

/// The face-down side: glazed blue with a pressed chalk pattern (quarter circles in the corners that meet the
/// neighbouring tiles' into full circles, and a four-petal flower in the middle).
struct MemoryTileBack: View {
    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [MemoryLook.backGlaze.color, MemoryLook.backGlazeDeep.color]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            let m = min(size.width, size.height)
            guard m > 8 else { return }
            let ink = MemoryLook.pattern.color
            let line = max(1, m * 0.03)
            // Corner quarter circles.
            let r = m * 0.24
            for corner in [CGPoint.zero, CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height),
                           CGPoint(x: size.width, y: size.height)] {
                ctx.stroke(Path(ellipseIn: CGRect(x: corner.x - r, y: corner.y - r, width: r * 2, height: r * 2)),
                           with: .color(ink.opacity(0.55)), lineWidth: line)
            }
            // The flower.
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let petal = m * 0.13
            for k in 0..<4 {
                let a = Double(k) * .pi / 2 + .pi / 4
                let p = CGPoint(x: c.x + CGFloat(cos(a)) * petal, y: c.y + CGFloat(sin(a)) * petal)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - petal * 0.75, y: p.y - petal * 0.75,
                                                width: petal * 1.5, height: petal * 1.5)),
                         with: .color(ink.opacity(0.5)))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - petal * 0.45, y: c.y - petal * 0.45,
                                            width: petal * 0.9, height: petal * 0.9)),
                     with: .color(MemoryLook.backGlazeDeep.color))
            // Glaze gloss over the top third.
            ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.38)),
                     with: .linearGradient(Gradient(colors: [.white.opacity(0.28), .white.opacity(0)]),
                                           startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.38)))
        }
    }
}

/// The light sheen over a tile's top third (a fixed world finish, the same in dark mode).
struct MemoryTileSheen<S: Shape>: View {
    let shape: S

    var body: some View {
        shape
            .fill(LinearGradient(stops: [.init(color: .white.opacity(0.45), location: 0),
                                         .init(color: .white.opacity(0), location: 0.38)],
                                 startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
    }
}

// MARK: - Turn line

/// Whose turn it is, on solid crockery: cream with ink, or painted in my deep colour while it is my move (with a
/// bounce of its symbol). With others at the table, a light tap when the turn comes to me; the rules already send
/// the haptics for a pair and a miss, and solo the turn never leaves me.
struct MemoryTurnLine: View {
    let text: String
    let isMyTurn: Bool
    let tint: Color
    let systemImage: String
    var tapsWhenMine = false

    @Environment(\.self) private var environment

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: systemImage)
                .symbolEffect(.bounce, value: isMyTurn)
                .contentTransition(.symbolEffect(.replace))
            SwapText(text)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(isMyTurn ? Color.readableLabel(on: tint, in: environment) : AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(minHeight: 44)
        .hudSolid(in: Capsule(), tint: isMyTurn ? tint : nil)
        .animation(AppTheme.Motion.state, value: isMyTurn)
        .sensoryFeedback(.impact(weight: .light), trigger: isMyTurn) { old, new in tapsWhenMine && !old && new }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}
#endif
