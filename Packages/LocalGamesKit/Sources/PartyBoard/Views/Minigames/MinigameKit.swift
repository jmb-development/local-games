#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// Shared pieces for the 2D minigames, so they share one look with the board: things on a kitchen table drawn in
// the kitchen palette (crockery, wood, cast iron), warm shadows, solid HUD surfaces, and the players' colours
// kept for the players (docs/ART_DIRECTION.md 9: "Minigames stay 2D and inherit the same table and HUD rules").

/// The minigame's one-line instruction or status over the table: rounded bold ink, centred, never a pun.
struct MiniHeadline: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.title3.weight(.bold))
            .fontDesign(.rounded)
            .foregroundStyle(AppTheme.Ink.primary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .contentTransition(.opacity)
    }
}

/// A big HUD number (score, taps) with an eyebrow under it, on the solid surface.
struct MiniScore: View {
    let value: String
    let caption: String

    var body: some View {
        VStack(spacing: 0) {
            Text(value)
                .textRole(.hudNumeralLarge)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption).textRole(.eyebrow)
        }
        .padding(.horizontal, AppTheme.Spacing.l)
        .padding(.vertical, AppTheme.Spacing.xs)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A ceramic dinner plate seen from above: a glazed rim, a slightly darker well, a hairline and a warm shadow.
struct CeramicPlate: View {
    var tint: Color = KitchenPalette.ceramic.color
    var rim: Color = KitchenPalette.glazes[1].color

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().fill(tint)
                // A thin painted band near the edge, like everyday crockery.
                Circle()
                    .strokeBorder(rim.opacity(0.75), lineWidth: max(2, d * 0.018))
                    .padding(d * 0.035)
                // The well: a touch darker, with a soft edge where the rim rises.
                Circle()
                    .fill(KitchenPalette.ceramic.mixed(with: KitchenPalette.wallZenith, amount: 0.35).color)
                    .padding(d * 0.14)
                Circle()
                    .strokeBorder(AppTheme.Shadow.warm.opacity(0.10), lineWidth: max(1, d * 0.012))
                    .padding(d * 0.14)
                // Glaze sheen across the top.
                Circle()
                    .fill(LinearGradient(colors: [KitchenPalette.chalk.color.opacity(0.55), .clear],
                                         startPoint: .top, endPoint: .center))
                Circle().strokeBorder(AppTheme.Shadow.warm.opacity(0.18), lineWidth: 1)
            }
            .frame(width: d, height: d)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .elevation(.lifted)
        .accessibilityHidden(true)
    }
}

/// A wooden table top or chopping board: light wood with a few soft grain lines, a darker edge and a warm shadow.
struct WoodSurface: View {
    var cornerRadius: CGFloat = AppTheme.Radius.card

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(KitchenPalette.woodLight.color)
            .overlay {
                Canvas { ctx, size in
                    // Gentle, uneven grain running the long way.
                    let lines = 9
                    for i in 0..<lines {
                        let x0 = size.width * (CGFloat(i) + 0.5) / CGFloat(lines)
                        var p = Path()
                        p.move(to: CGPoint(x: x0, y: 0))
                        let steps = 12
                        for k in 1...steps {
                            let y = size.height * CGFloat(k) / CGFloat(steps)
                            let wave = sin(CGFloat(k) * 0.9 + CGFloat(i) * 1.7) * size.width * 0.012
                            p.addLine(to: CGPoint(x: x0 + wave, y: y))
                        }
                        ctx.stroke(p, with: .color(KitchenPalette.woodDark.color.opacity(i % 3 == 0 ? 0.18 : 0.1)),
                                   lineWidth: i % 3 == 0 ? 2 : 1)
                    }
                }
                .clipShape(shape)
            }
            .overlay { shape.strokeBorder(KitchenPalette.woodDark.color.opacity(0.55), lineWidth: 2) }
            .elevation(.resting)
            .accessibilityHidden(true)
    }
}

/// A cast-iron pan seen from above (no handle): matt near-black with a warmer rim highlight.
struct CastIronPan: View {
    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().fill(MiniPalette.castIron.color)
                Circle()
                    .strokeBorder(MiniPalette.castIronRim.color, lineWidth: max(3, d * 0.045))
                Circle()
                    .strokeBorder(KitchenPalette.chalk.color.opacity(0.08), lineWidth: 1)
                    .padding(d * 0.06)
            }
            .frame(width: d, height: d)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .elevation(.resting)
        .accessibilityHidden(true)
    }
}

/// A big tap pad (Whisk, Pull, Blow): a painted, glazed slab in a deep colour with a readable label, pressing in
/// while touched. Draws only; the game keeps its own gesture.
struct MiniPad<Content: View>: View {
    let fill: Color
    var pressed = false
    var cornerRadius: CGFloat = AppTheme.Radius.sheet
    @ViewBuilder let label: () -> Content
    @Environment(\.self) private var environment

    init(fill: Color, pressed: Bool = false, cornerRadius: CGFloat = AppTheme.Radius.sheet,
         @ViewBuilder label: @escaping () -> Content) {
        self.fill = fill
        self.pressed = pressed
        self.cornerRadius = cornerRadius
        self.label = label
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        label()
            .foregroundStyle(Color.readableLabel(on: fill, in: environment))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(fill, in: shape)
            .glazeFinish(shape)
            .overlay { shape.strokeBorder(AppTheme.Shadow.warm.opacity(0.22), lineWidth: AppTheme.Stroke.hairline) }
            .elevation(pressed ? .contact : .resting)
            .scaleEffect(pressed ? AppTheme.Motion.pressScale : 1)
            .animation(AppTheme.Motion.press, value: pressed)
    }
}

/// My deep player colour (buttons, pads, the stick).
func myDeepColour(_ me: PlayerID, in players: [PlayerInfo]) -> Color {
    Color(buttonPaletteIndex: partyPlayer(me, in: players).colorIndex)
}
#endif
