#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// MARK: - The kitchen at night
//
// Werewolf is played round a kitchen table, and the table tells the time. The top of the screen is the kitchen wall
// with a window and a pendant lamp; the play happens on a wooden table under it. In the evening (the role reveal)
// the window turns to dusk and the lamp comes on; at night the window is dark with a moon over the hills, the lamp
// throws a warm pool of light on the table and the room around it dims (the shell switches to its dark, lamp-lit
// colours); at dawn the sun comes up and the lamp goes off. Warm, never spooky: no monsters, no blood, no red skies.
//
// Every colour comes from `KitchenPalette` / `AppTheme` (mixed here, never a literal hex in a view). The table and the
// window are world objects, so they keep their colours in dark mode; the wall is `Surface.base` and follows the shell.
// Each drawing is a Canvas whose only inputs are its size and a mood, so a vote or a tick never redraws them; the
// mood changes cross-fade separate layers.

enum WerewolfLook {
    // The table.
    static let wood = KitchenPalette.woodLight
    static let woodShade = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.45)
    static let grain = KitchenPalette.woodDark
    static let woodLip = KitchenPalette.woodRaw

    // The window.
    static let frame = KitchenPalette.cabinetCream
    static let frameShade = KitchenPalette.cabinetCream.mixed(with: KitchenPalette.woodDark, amount: 0.35)
    static let sill = KitchenPalette.woodLight
    static let curtain = KitchenPalette.linen
    static let curtainFold = KitchenPalette.linen.mixed(with: KitchenPalette.woodDark, amount: 0.22)

    // The lamp.
    static let shade = KitchenPalette.terracottaPot
    static let shadeRim = KitchenPalette.terracottaPot.mixed(with: KitchenPalette.contact, amount: 0.3)
    static let bulbOn = KitchenPalette.butter
    static let bulbOff = KitchenPalette.chalk.mixed(with: KitchenPalette.stoneFleck, amount: 0.25)
    static let lampLight = KitchenPalette.keyLight

    /// The sky in the window, top and bottom.
    static func sky(_ mood: WerewolfMood) -> (top: HexColor, bottom: HexColor) {
        switch mood {
        case .day:
            return (KitchenPalette.windowSky.mixed(with: KitchenPalette.glazes[1], amount: 0.35),
                    KitchenPalette.windowSky.mixed(with: KitchenPalette.chalk, amount: 0.45))
        case .evening:
            return (KitchenPalette.glazes[1].mixed(with: KitchenPalette.ginghamBlue, amount: 0.35),
                    KitchenPalette.skyWarmth.mixed(with: KitchenPalette.glazes[2], amount: 0.45))
        case .night:
            return (KitchenPalette.ginghamBlue.mixed(with: KitchenPalette.contact, amount: 0.62),
                    KitchenPalette.ginghamBlue.mixed(with: KitchenPalette.contact, amount: 0.4))
        case .dawn:
            return (KitchenPalette.glazes[1].mixed(with: KitchenPalette.chalk, amount: 0.3),
                    KitchenPalette.skyWarmth)
        }
    }

    /// The hills outside, and the little house on them.
    static func hills(_ mood: WerewolfMood) -> HexColor {
        switch mood {
        case .day: return KitchenPalette.leaf.mixed(with: KitchenPalette.windowSky, amount: 0.45)
        case .dawn: return KitchenPalette.leaf.mixed(with: KitchenPalette.skyWarmth, amount: 0.5)
        case .evening: return KitchenPalette.leaf.mixed(with: KitchenPalette.contact, amount: 0.5)
        case .night: return KitchenPalette.ginghamBlue.mixed(with: KitchenPalette.contact, amount: 0.78)
        }
    }

    /// The sun (or moon) disc.
    static func light(_ mood: WerewolfMood) -> HexColor {
        switch mood {
        case .night: return KitchenPalette.chalk.mixed(with: KitchenPalette.butter, amount: 0.3)
        case .evening: return KitchenPalette.butter.mixed(with: KitchenPalette.terracottaPot, amount: 0.35)
        case .dawn, .day: return KitchenPalette.butter
        }
    }
}

// MARK: - Room

/// The wall behind everything: the shell's base colour (walnut at night, because the shell goes dark), with the
/// lamp's warm light spreading from the top at night and a peach wash at dawn.
struct WerewolfRoom: View {
    let mood: WerewolfMood

    var body: some View {
        ZStack {
            AppTheme.Surface.base
            RadialGradient(colors: [WerewolfLook.lampLight.color.opacity(0.2), WerewolfLook.lampLight.color.opacity(0)],
                           center: .top, startRadius: 0, endRadius: 460)
                .opacity(mood == .night ? 1 : 0)
            LinearGradient(colors: [KitchenPalette.skyWarmth.color.opacity(0.4), KitchenPalette.skyWarmth.color.opacity(0)],
                           startPoint: .top, endPoint: .center)
                .opacity(mood == .dawn ? 1 : 0)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: mood)
        .accessibilityHidden(true)
    }
}

// MARK: - Table

/// The wooden kitchen table the play sits on: lengthwise boards with grain and seams, a lit front lip, and at night
/// the room dimmed around the warm pool of light under the lamp.
struct WerewolfTableTop: View {
    let mood: WerewolfMood

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
        ZStack {
            WoodBoards()
            // Dim the table away from the lamp: lightest straight under it, darkest at the far corners.
            Rectangle()
                .fill(KitchenPalette.contact.color)
                .mask {
                    RadialGradient(colors: [Color.black.opacity(0.22), Color.black],
                                   center: UnitPoint(x: 0.5, y: 0), startRadius: 40, endRadius: 560)
                }
                .opacity(mood.tableDim)
            // The lamp's warm pool.
            RadialGradient(colors: [WerewolfLook.lampLight.color.opacity(0.32), WerewolfLook.lampLight.color.opacity(0)],
                           center: UnitPoint(x: 0.5, y: 0), startRadius: 0, endRadius: 320)
                .opacity(mood.lampOn ? 1 : 0)
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(WerewolfLook.woodLip.color.opacity(0.7), lineWidth: 1.5) }
        .shadow(color: AppTheme.Shadow.warm.opacity(0.22), radius: 6, y: -1)
        .animation(.easeInOut(duration: 0.8), value: mood)
        .accessibilityHidden(true)
    }
}

/// Wood boards running away from the player, drawn once per size.
private struct WoodBoards: View {
    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [WerewolfLook.wood.color, WerewolfLook.wood.mixed(with: WerewolfLook.woodShade, amount: 0.6).color]),
                startPoint: .zero, endPoint: CGPoint(x: size.width * 0.35, y: size.height)))
            let plank: CGFloat = 72
            // Centre the boards, so the seams sit symmetrically on any width.
            var left = (size.width.truncatingRemainder(dividingBy: plank) - plank) / 2
            var board = 0
            while left < size.width {
                for k in 0..<6 {
                    let x0 = left + 7 + CGFloat(k) * (plank - 14) / 5
                    let phase = Double(board * 7 + k) * 1.37
                    var line = Path()
                    line.move(to: CGPoint(x: x0, y: 0))
                    var y: CGFloat = 0
                    while y <= size.height + 14 {
                        let wave = sin(Double(y) / 84 + phase) * 1.8 + sin(Double(y) / 27 + phase * 2) * 0.5
                        line.addLine(to: CGPoint(x: x0 + CGFloat(wave), y: y))
                        y += 14
                    }
                    ctx.stroke(line, with: .color(WerewolfLook.grain.color.opacity(k % 3 == 0 ? 0.16 : 0.08)),
                               lineWidth: k % 3 == 0 ? 1.2 : 0.7)
                }
                let seam = left + plank
                ctx.fill(Path(CGRect(x: seam - 1, y: 0, width: 1.5, height: size.height)),
                         with: .color(WerewolfLook.grain.color.opacity(0.42)))
                ctx.fill(Path(CGRect(x: seam + 0.5, y: 0, width: 1, height: size.height)),
                         with: .color(WerewolfLook.woodLip.color.opacity(0.3)))
                left = seam
                board += 1
            }
        }
    }
}

// MARK: - Window and lamp

/// The kitchen window and the pendant lamp beside it, at the top of the screen: the clock of the game.
struct KitchenCorner: View {
    let mood: WerewolfMood
    static let height: CGFloat = 72

    var body: some View {
        HStack(alignment: .top, spacing: AppTheme.Spacing.xxs) {
            KitchenWindow(mood: mood)
                .frame(width: 96, height: Self.height)
            PendantLamp(isOn: mood.lampOn)
                .frame(width: 34, height: Self.height)
        }
        .animation(.easeInOut(duration: 0.8), value: mood)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
    }

    private var label: String {
        switch mood {
        case .evening: return "Evening. The lamp is on."
        case .night: return "Night. The lamp is on."
        case .dawn: return "Dawn."
        case .day: return "Daytime."
        }
    }
}

/// A cream-framed window with a café curtain each side and a wooden sill. Each mood's view is its own layer, so a
/// change of mood is a cross-fade, never a redraw mid-animation.
private struct KitchenWindow: View {
    let mood: WerewolfMood

    var body: some View {
        ZStack {
            ZStack {
                ForEach(WerewolfMood.allCases, id: \.self) { m in
                    WindowView(mood: m).opacity(m == mood ? 1 : 0)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            .padding(EdgeInsets(top: 5, leading: 9, bottom: 11, trailing: 9))
            WindowFrame()
        }
    }
}

/// The view through the window in one mood: sky, sun or moon and stars, hills and a little house.
private struct WindowView: View {
    let mood: WerewolfMood
    private static let stars = WerewolfStar.field(count: 16, seed: 11)

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let sky = WerewolfLook.sky(mood)
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [sky.top.color, sky.bottom.color]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            let light = WerewolfLook.light(mood).color
            let g = ctx
            func disc(_ c: CGPoint, _ r: CGFloat, glow: Double) {
                let halo = CGRect(x: c.x - r * 2.6, y: c.y - r * 2.6, width: r * 5.2, height: r * 5.2)
                g.fill(Path(ellipseIn: halo), with: .radialGradient(
                    Gradient(colors: [light.opacity(glow), light.opacity(0)]), center: c, startRadius: r, endRadius: r * 2.6))
                g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(light))
            }
            switch mood {
            case .night:
                for star in Self.stars {
                    let s = CGFloat(star.size) * 0.7
                    ctx.fill(Path(ellipseIn: CGRect(x: CGFloat(star.x) * w, y: CGFloat(star.y) * h * 0.8, width: s, height: s)),
                             with: .color(KitchenPalette.chalk.color.opacity(star.alpha)))
                }
                disc(CGPoint(x: w * 0.7, y: h * 0.3), h * 0.13, glow: 0.35)
            case .evening:
                disc(CGPoint(x: w * 0.3, y: h * 0.7), h * 0.15, glow: 0.45)
            case .dawn:
                disc(CGPoint(x: w * 0.55, y: h * 0.74), h * 0.17, glow: 0.55)
            case .day:
                disc(CGPoint(x: w * 0.76, y: h * 0.24), h * 0.1, glow: 0.4)
                let cloud = KitchenPalette.chalk.color.opacity(0.85)
                ctx.fill(Path(roundedRect: CGRect(x: w * 0.12, y: h * 0.26, width: w * 0.3, height: h * 0.1), cornerRadius: h * 0.05),
                         with: .color(cloud))
                ctx.fill(Path(ellipseIn: CGRect(x: w * 0.18, y: h * 0.17, width: w * 0.14, height: h * 0.16)), with: .color(cloud))
            }
            // Two soft hills, and a little house on the near one.
            let hill = WerewolfLook.hills(mood)
            var far = Path()
            far.move(to: CGPoint(x: 0, y: h))
            far.addLine(to: CGPoint(x: 0, y: h * 0.74))
            far.addQuadCurve(to: CGPoint(x: w, y: h * 0.7), control: CGPoint(x: w * 0.6, y: h * 0.52))
            far.addLine(to: CGPoint(x: w, y: h))
            far.closeSubpath()
            ctx.fill(far, with: .color(hill.mixed(with: sky.bottom, amount: 0.4).color))
            var near = Path()
            near.move(to: CGPoint(x: 0, y: h))
            near.addLine(to: CGPoint(x: 0, y: h * 0.8))
            near.addQuadCurve(to: CGPoint(x: w, y: h * 0.86), control: CGPoint(x: w * 0.3, y: h * 0.64))
            near.addLine(to: CGPoint(x: w, y: h))
            near.closeSubpath()
            ctx.fill(near, with: .color(hill.color))
            let house = CGRect(x: w * 0.2, y: h * 0.66, width: w * 0.12, height: h * 0.11)
            let houseColour = hill.mixed(with: KitchenPalette.contact, amount: 0.35).color
            ctx.fill(Path(house), with: .color(houseColour))
            var roof = Path()
            roof.move(to: CGPoint(x: house.minX - 1.5, y: house.minY))
            roof.addLine(to: CGPoint(x: house.midX, y: house.minY - house.height * 0.7))
            roof.addLine(to: CGPoint(x: house.maxX + 1.5, y: house.minY))
            roof.closeSubpath()
            ctx.fill(roof, with: .color(houseColour))
            if mood.lampOn {
                // Someone else is up late too: a lit window, warm, not eerie.
                ctx.fill(Path(CGRect(x: house.midX - 1.5, y: house.midY - 1.5, width: 3, height: 3)),
                         with: .color(KitchenPalette.butter.color))
            }
        }
    }
}

/// The frame, glazing bars, curtains and sill, drawn once and laid over the view.
private struct WindowFrame: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let frame = CGRect(x: 4, y: 0, width: w - 8, height: h - 6)
            let pane = CGRect(x: 9, y: 5, width: w - 18, height: h - 16)
            var surround = Path(roundedRect: frame, cornerRadius: 4, style: .continuous)
            surround.addRoundedRect(in: pane, cornerSize: CGSize(width: 2, height: 2))
            ctx.fill(surround, with: .color(WerewolfLook.frame.color), style: FillStyle(eoFill: true))
            ctx.stroke(Path(roundedRect: frame, cornerRadius: 4, style: .continuous),
                       with: .color(WerewolfLook.frameShade.color.opacity(0.7)), lineWidth: 0.75)
            ctx.stroke(Path(roundedRect: pane, cornerRadius: 2), with: .color(WerewolfLook.frameShade.color.opacity(0.8)), lineWidth: 1)
            // Glazing bars.
            ctx.fill(Path(CGRect(x: pane.midX - 1.25, y: pane.minY, width: 2.5, height: pane.height)),
                     with: .color(WerewolfLook.frame.color))
            ctx.fill(Path(CGRect(x: pane.minX, y: pane.minY + pane.height * 0.42 - 1.25, width: pane.width, height: 2.5)),
                     with: .color(WerewolfLook.frame.color))
            // A faint reflection across the glass.
            var sheen = Path()
            sheen.move(to: CGPoint(x: pane.minX + pane.width * 0.08, y: pane.maxY))
            sheen.addLine(to: CGPoint(x: pane.minX + pane.width * 0.2, y: pane.maxY))
            sheen.addLine(to: CGPoint(x: pane.minX + pane.width * 0.52, y: pane.minY))
            sheen.addLine(to: CGPoint(x: pane.minX + pane.width * 0.4, y: pane.minY))
            sheen.closeSubpath()
            ctx.fill(sheen, with: .color(KitchenPalette.chalk.color.opacity(0.12)))
            // Café curtains, gathered at each side.
            for side in [0, 1] {
                let x0 = side == 0 ? frame.minX + 1 : frame.maxX - 1
                let dir: CGFloat = side == 0 ? 1 : -1
                var drape = Path()
                drape.move(to: CGPoint(x: x0, y: pane.minY - 2))
                drape.addLine(to: CGPoint(x: x0 + dir * pane.width * 0.26, y: pane.minY - 2))
                drape.addQuadCurve(to: CGPoint(x: x0 + dir * pane.width * 0.1, y: pane.maxY),
                                   control: CGPoint(x: x0 + dir * pane.width * 0.08, y: pane.midY))
                drape.addLine(to: CGPoint(x: x0, y: pane.maxY))
                drape.closeSubpath()
                ctx.fill(drape, with: .color(WerewolfLook.curtain.color))
                var fold = Path()
                fold.move(to: CGPoint(x: x0 + dir * pane.width * 0.14, y: pane.minY))
                fold.addQuadCurve(to: CGPoint(x: x0 + dir * pane.width * 0.05, y: pane.maxY - 2),
                                  control: CGPoint(x: x0 + dir * pane.width * 0.05, y: pane.midY))
                ctx.stroke(fold, with: .color(WerewolfLook.curtainFold.color), lineWidth: 1)
            }
            // Curtain rail.
            ctx.fill(Path(roundedRect: CGRect(x: frame.minX - 2, y: pane.minY - 4, width: frame.width + 4, height: 2.5), cornerRadius: 1.25),
                     with: .color(WerewolfLook.frameShade.color))
            // Sill, with a lit top edge and a soft shadow under it.
            let sill = CGRect(x: 0, y: h - 8, width: w, height: 7)
            ctx.fill(Path(roundedRect: sill.offsetBy(dx: 0, dy: 1.5), cornerRadius: 2), with: .color(AppTheme.Shadow.warm.opacity(0.25)))
            ctx.fill(Path(roundedRect: sill, cornerRadius: 2), with: .color(WerewolfLook.sill.color))
            ctx.fill(Path(CGRect(x: 1, y: sill.minY, width: w - 2, height: 1.5)), with: .color(KitchenPalette.woodRaw.color))
        }
    }
}

/// An enamel pendant lamp on a cord. On, its bulb glows butter and light falls below it.
private struct PendantLamp: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            RadialGradient(colors: [WerewolfLook.bulbOn.color.opacity(0.6), WerewolfLook.bulbOn.color.opacity(0)],
                           center: UnitPoint(x: 0.5, y: 0.64), startRadius: 2, endRadius: 34)
                .opacity(isOn ? 1 : 0)
            Canvas { ctx, size in
                let cx = size.width / 2
                let top = size.height * 0.42
                ctx.fill(Path(CGRect(x: cx - 0.75, y: 0, width: 1.5, height: top + 4)), with: .color(KitchenPalette.rubber.color))
                let half = size.width * 0.46
                var dome = Path()
                dome.move(to: CGPoint(x: cx - half, y: top + 14))
                dome.addQuadCurve(to: CGPoint(x: cx + half, y: top + 14), control: CGPoint(x: cx, y: top - 10))
                dome.closeSubpath()
                ctx.fill(dome, with: .color(WerewolfLook.shade.color))
                // Enamel gloss on the dome.
                var gloss = ctx
                gloss.clip(to: dome)
                gloss.fill(Path(ellipseIn: CGRect(x: cx - half * 0.7, y: top + 1, width: half * 0.7, height: 6)),
                           with: .color(KitchenPalette.chalk.color.opacity(0.35)))
                ctx.fill(Path(roundedRect: CGRect(x: cx - half, y: top + 12.5, width: half * 2, height: 3), cornerRadius: 1.5),
                         with: .color(WerewolfLook.shadeRim.color))
                let bulb = CGRect(x: cx - 5, y: top + 14, width: 10, height: 9)
                ctx.fill(Path(ellipseIn: bulb), with: .color((isOn ? WerewolfLook.bulbOn : WerewolfLook.bulbOff).color))
            }
        }
    }
}

// MARK: - Shared pieces

extension View {
    /// A piece of crockery on the table: content padded on a cream card with hairline, glaze and a resting shadow.
    func tableCard(padding: CGFloat = AppTheme.Spacing.m, alignment: Alignment = .center) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: alignment)
            .cardSurface(radius: AppTheme.Radius.card)
    }

    /// Set down on the table: a 12 pt rise and fade on `setDown`, 40 ms apart by `order` (capped at six). Under
    /// Reduce Motion it is a short fade.
    func settleIn(order: Int = 0) -> some View { modifier(SettleIn(order: order)) }
}

private struct SettleIn: ViewModifier {
    let order: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : AppTheme.Motion.entranceRise)
            .onAppear {
                let delay = reduceMotion ? 0 : Double(min(order, AppTheme.Motion.entranceStaggerCap)) * AppTheme.Motion.entranceStagger
                withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion).delay(delay)) {
                    shown = true
                }
            }
    }
}

/// How many have acted so far, as a row of counters (filled for done). Counts only: nobody learns who.
struct ProgressPips: View {
    let done: Int
    let total: Int

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xxs) {
            ForEach(0..<max(0, total), id: \.self) { k in
                Circle()
                    .fill(k < done ? AppTheme.Ink.primary : AppTheme.Surface.oat)
                    .overlay { Circle().strokeBorder(AppTheme.Line.hairline, lineWidth: k < done ? 0 : AppTheme.Stroke.hairline) }
                    .frame(width: 10, height: 10)
                    .scaleEffect(k < done ? 1 : 0.8)
            }
        }
        .animation(AppTheme.Motion.hop, value: done)
        .accessibilityHidden(true)
    }
}

/// The one-line status at the top: cream crockery normally, painted terracotta when it is waiting on me (with one
/// bounce of its symbol and a light tap as it turns).
struct WerewolfStatusLine: View {
    let text: String
    let needsMe: Bool
    let systemImage: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: needsMe ? "hand.point.down.fill" : systemImage)
                .symbolEffect(.bounce, value: needsMe)
                .contentTransition(.symbolEffect(.replace))
            SwapText(text)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(needsMe ? AppTheme.Label.onTerracotta : AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(maxWidth: .infinity, minHeight: 44)
        .hudSolid(in: Capsule(), tint: needsMe ? AppTheme.Accent.terracotta : nil)
        .animation(AppTheme.Motion.state, value: needsMe)
        .sensoryFeedback(.impact(weight: .light), trigger: needsMe) { _, new in new }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// A round cream button for the top bar (44 pt hit target).
struct WerewolfIconLabel: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.body.weight(.semibold))
            .foregroundStyle(AppTheme.Ink.primary)
            .frame(width: 40, height: 40)
            .hudSolid(in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(.circle)
    }
}

/// The phase countdown as a little cream wall clock, driven locally from when this phase arrived.
struct PhaseClock: View {
    let start: Date
    let duration: Double
    var size: CGFloat = 44

    var body: some View {
        TimelineView(.periodic(from: start, by: 0.25)) { timeline in
            CountdownRing(remaining: duration - timeline.date.timeIntervalSince(start), total: duration,
                          size: size, tint: AppTheme.Accent.terracotta)
        }
        .padding(size * 0.1)
        .background(AppTheme.Surface.card, in: .circle)
        .glazeFinish(Circle())
        .overlay { Circle().strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
        .elevation(.contact)
    }
}
#endif
