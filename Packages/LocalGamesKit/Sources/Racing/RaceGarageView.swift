import Foundation
import GameCore

/// Where a phone keeps its kart between races and matches.
public enum RaceGarage {
    /// `UserDefaults` key of this phone's `KartBuild.code`.
    public static let storageKey = "racing.kartBuild"
}

#if os(iOS)
import SwiftUI
import AppUI

/// The garage: build your kart from a body, wheels and a topping. A side-on drawing of the kart in my colour, four
/// stat bars (each part trades one thing for another), a row of chips per slot with the picked part's blurb, the
/// steering choice, and everyone else's karts underneath. Every tap is sent at once and remembered on this phone,
/// so the next race (and the next match) starts with the same kart.
///
/// This is the whole garage in one column (the "Swap parts" sheet between cup races). The vote screen uses the two
/// halves itself, `KartGarageSummary` pinned above a scrolling `KartGarageOptions`, so the kart stays in view.
struct KartGarage: View {
    let context: GameViewContext<Racing>
    /// This phone's kart (`KartBuild.code`), shared with `RacingView` through `@AppStorage`.
    @Binding var savedBuild: Int
    /// Leave out the other drivers' karts (when space is short).
    var showsGrid = true
    /// The padding between this view and the edge of whatever holds it; the chip rows scroll out to that edge.
    var edgeInset: CGFloat = AppTheme.Spacing.m

    var body: some View {
        let build = KartBuild(code: savedBuild) ?? .standard
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            KartGarageSummary(build: build, colorIndex: colorIndex, showsTitle: false)
            KartGarageOptions(context: context, savedBuild: $savedBuild, showsGrid: showsGrid, edgeInset: edgeInset)
        }
    }

    private var colorIndex: Int { context.player(context.me)?.colorIndex ?? 1 }
}

/// The top of the garage: my kart drawn in my colour beside its four stat bars, optionally under a "Garage" title.
/// 82 pt tall with the title (22 + 4 + a 56 pt picture beside the 64 pt bars) and about 254 pt wide at the least
/// (a 96 pt picture, 12, 142 pt of bars); the picture gives up width first.
struct KartGarageSummary: View {
    let build: KartBuild
    let colorIndex: Int
    /// Show "Garage" above the picture (off where a navigation title already says it).
    var showsTitle = true

    var body: some View {
        HStack(alignment: .bottom, spacing: AppTheme.Spacing.s) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                if showsTitle {
                    Label("Garage", systemImage: "wrench.and.screwdriver.fill")
                        .textRole(.cardTitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                KartPreview(build: build, colorIndex: colorIndex)
                    .frame(minWidth: 72, maxWidth: 112)
                    .frame(height: showsTitle ? 56 : 70)
                    .accessibilityHidden(true)
            }
            KartStatBars(stats: build.stats, tint: Color(buttonPaletteIndex: colorIndex))
                .layoutPriority(1)
        }
        .fontDesign(.rounded)
    }
}

/// The choices in the garage: a chip row per part slot (each with the picked part's blurb), the steering scheme,
/// and the other drivers' karts. Chip rows scroll sideways out to the edge of the panel, fading there so the next
/// chip visibly peeks out.
struct KartGarageOptions: View {
    let context: GameViewContext<Racing>
    /// This phone's kart (`KartBuild.code`), shared with `RacingView` through `@AppStorage`.
    @Binding var savedBuild: Int
    /// Leave out the other drivers' karts (when space is short).
    var showsGrid = true
    /// The padding between this view and the edge of the panel holding it (the chip rows reach out to that edge).
    var edgeInset: CGFloat = AppTheme.Spacing.m
    /// This phone's steering scheme (`RaceSteering`): a local setting, never sent.
    @AppStorage(RaceSteering.storageKey) private var steeringRaw = RaceSteering.defaultScheme.rawValue

    var body: some View {
        let build = KartBuild(code: savedBuild) ?? .standard
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            ForEach(KartPart.Slot.allCases, id: \.self) { slot in
                partRow(slot, build: build)
            }
            steeringRow
            if showsGrid { grid }
        }
        .fontDesign(.rounded)
        .sensoryFeedback(.selection, trigger: savedBuild)
    }

    /// One slot: its name and the picked part's blurb (16 pt), then the chips (44 pt with their hit area).
    private func partRow(_ slot: KartPart.Slot, build: KartBuild) -> some View {
        let picked = build.part(slot)
        return VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(slot.title)
                    .textRole(.eyebrow)
                Text(picked.blurb)
                    .font(.caption)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(KartParts.parts(slot)) { part in
                        ChipButton(part.name, systemImage: part.symbol, isSelected: part == picked,
                                   tint: Color(buttonPaletteIndex: colorIndex),
                                   selectedLabel: Color.readableLabel(onButtonPaletteIndex: colorIndex)) {
                            pick(build.with(slot, part.index))
                        }
                        .accessibilityLabel(Text("\(part.name). \(part.blurb)"))
                    }
                }
            }
            .modifier(EdgeFadedScroller(inset: edgeInset))
        }
    }

    /// How this phone steers: Simple (the screen's halves) or Buttons, with one line on how it works.
    private var steeringRow: some View {
        let scheme = RaceSteering(stored: steeringRaw)
        return VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
            Text("Steering")
                .textRole(.eyebrow)
            Picker("Steering", selection: $steeringRaw) {
                ForEach(RaceSteering.allCases, id: \.self) { option in
                    Text(option.title).tag(option.rawValue)
                }
            }
            .pickerStyle(.segmented)
            Text(scheme.explanation)
                .font(.caption)
                .foregroundStyle(AppTheme.Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
        .sensoryFeedback(.selection, trigger: steeringRaw)
    }

    /// Everyone else's karts, as the host has them (people who haven't built one yet show the standard kart).
    @ViewBuilder
    private var grid: some View {
        let others = context.publicView.cars.filter { $0.id != context.me }
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                Text("On the grid")
                    .textRole(.eyebrow)
                ScrollView(.horizontal) {
                    HStack(spacing: AppTheme.Spacing.s) {
                        ForEach(others) { car in
                            if let player = context.player(car.id) {
                                VStack(spacing: 2) {
                                    ZStack(alignment: .topLeading) {
                                        KartPreview(build: car.kartBuild, colorIndex: player.colorIndex)
                                            .frame(width: 64, height: 40)
                                        PlayerAvatarView(player: player, size: 20)
                                            .offset(x: -4, y: -6)
                                    }
                                    Text(player.name)
                                        .font(.caption2.weight(.semibold))
                                        .lineLimit(1)
                                        .frame(maxWidth: 72)
                                }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(Text("\(player.name): \(car.kartBuild.bodyPart.name) on "
                                                         + "\(car.kartBuild.wheelPart.name) with \(car.kartBuild.toppingPart.name)"))
                            }
                        }
                    }
                    .padding(.top, 6)
                    // The avatar badge hangs 4 pt off the first kart's leading edge.
                    .padding(.leading, AppTheme.Spacing.xxs)
                }
                .modifier(EdgeFadedScroller(inset: edgeInset))
            }
        }
    }

    private func pick(_ build: KartBuild) {
        guard build.code != savedBuild else { return }
        savedBuild = build.code
        let phase = context.publicView.phase
        if phase == .setup || phase == .countdown || phase == .standings {
            context.send(.build(build.code))
        }
    }

    private var colorIndex: Int { context.player(context.me)?.colorIndex ?? 1 }
}

/// A sideways scroller that runs out to its panel's edge (`inset` past the content column on each side) and fades
/// there, so a chip cut by the edge fades out instead of being sliced, and the row reads as "there is more". At rest
/// the first chip lines up with the column; the trailing margin lets the last chip scroll fully clear of the fade.
private struct EdgeFadedScroller: ViewModifier {
    let inset: CGFloat
    /// Width of the trailing fade (it starts `fade - inset` inside the content column).
    private let fade: CGFloat = 36

    func body(content: Content) -> some View {
        content
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .contentMargins(.leading, inset, for: .scrollContent)
            .contentMargins(.trailing, fade, for: .scrollContent)
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: inset)
                    Rectangle().fill(.black)
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: fade)
                }
            }
            .padding(.horizontal, -inset)
    }
}

/// Speed, pickup, grip and weight as short bars around a middle mark: longer than the mark is better than the
/// standard kart, shorter is worse. Every kart has as much above the mark as below it. A grid, so the name column
/// grows with Dynamic Type instead of truncating; about 142 pt wide and 64 pt tall at the default size.
struct KartStatBars: View {
    let stats: KartStats
    let tint: Color

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: AppTheme.Spacing.xxs) {
            ForEach(Array(zip(KartStats.names, stats.all).enumerated()), id: \.offset) { index, pair in
                GridRow {
                    Image(systemName: KartStats.symbols[index])
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .frame(minWidth: 16)
                        .accessibilityHidden(true)
                    Text(pair.0)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityValue(Text(Self.spoken(pair.1)))
                    bar(pips: pair.1)
                        .accessibilityHidden(true)
                }
            }
        }
        .animation(.snappy, value: stats)
    }

    /// Six segments: the first three are the standard kart, pips add or take away from there.
    private func bar(pips: Int) -> some View {
        let filled = min(max(3 + pips, 0), 6)
        return HStack(spacing: 2) {
            ForEach(0..<6, id: \.self) { i in
                Capsule()
                    .fill(i < filled ? (i >= 3 ? tint : AppTheme.Ink.tertiary) : AppTheme.Surface.oat)
                    .frame(width: 10, height: 7)
            }
        }
    }

    static func spoken(_ pips: Int) -> String {
        switch pips {
        case ..<(-1): return "much lower"
        case -1: return "lower"
        case 0: return "normal"
        case 1: return "higher"
        default: return "much higher"
        }
    }
}

/// A side-on drawing of a kart (facing right) in a player's colours: its body as a lacquered toy piece (`toyFill`:
/// bright paint, top gloss, deep edge), two of its wheels and its topping, all in the kitchen palette. The same
/// shapes the 3D karts are built from, so a kart is recognisable on the vote screen and on the track.
struct KartPreview: View {
    let build: KartBuild
    let colorIndex: Int

    var body: some View {
        let color = Color(paletteIndex: colorIndex)
        let deep = Color(buttonPaletteIndex: colorIndex)
        Canvas { ctx, size in
            let w = Double(size.width), h = Double(size.height)
            // Unit box: the kart is drawn in a 100 x 62 space, scaled to fit.
            let s = min(w / 100, h / 62)
            let ox = (w - 100 * s) / 2, oy = (h - 62 * s) / 2
            func r(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
                CGRect(x: ox + x * s, y: oy + y * s, width: width * s, height: height * s)
            }
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
            let outline = GraphicsContext.Shading.color(KitchenPalette.contact.color.opacity(0.35))
            let white = GraphicsContext.Shading.color(KitchenPalette.ceramic.color)
            let steel = KitchenPalette.steel.color, brushed = KitchenPalette.steelBrushed.color
            let rubber = KitchenPalette.rubber.color
            /// The body: lacquered toy paint with its deep edge, no drop shadow (the drawing sits in a card).
            func paintBody(_ path: Path) { ctx.toyFill(path, colour: color, deep: deep, lift: 0) }

            // Topping behind the body first (spoon spoiler, whisk), so the body overlaps their stems.
            switch build.topping {
            case 1:
                ctx.stroke(Path { $0.move(to: p(14, 30)); $0.addLine(to: p(8, 10)) },
                           with: .color(brushed), lineWidth: 3 * s)
                let bowl = Path(ellipseIn: r(-2, 4, 18, 9))
                ctx.fill(bowl, with: .color(steel))
                ctx.stroke(bowl, with: outline, lineWidth: 1)
            case 2:
                ctx.stroke(Path { $0.move(to: p(16, 30)); $0.addLine(to: p(12, 16)) },
                           with: .color(KitchenPalette.woodDark.color), lineWidth: 3 * s)
                for k in 0..<3 {
                    let loop = Path(ellipseIn: r(4 + Double(k) * 2.5, 0, 12 - Double(k) * 5 + 4, 18))
                    ctx.stroke(loop, with: .color(steel), lineWidth: 1.6 * s)
                }
            default: break
            }

            // Body.
            let top: Double
            switch build.body {
            case 1:   // Toaster: a tall rounded box with two slots and a slice of toast popping up.
                let toast = Path(roundedRect: r(40, 4, 20, 16), cornerRadius: 4 * s)
                ctx.fill(toast, with: .color(KitchenPalette.crust.color))
                ctx.stroke(toast, with: outline, lineWidth: 1)
                paintBody(Path(roundedRect: r(14, 12, 72, 34), cornerRadius: 9 * s))
                ctx.fill(Path(roundedRect: r(20, 11, 60, 3), cornerRadius: 1.5 * s), with: .color(brushed))
                ctx.fill(Path(roundedRect: r(28, 11.5, 26, 2), cornerRadius: 1 * s), with: .color(rubber.opacity(0.7)))
                ctx.fill(Path(roundedRect: r(58, 11.5, 18, 2), cornerRadius: 1 * s), with: .color(rubber.opacity(0.7)))
                ctx.fill(Path(roundedRect: r(80, 24, 8, 4), cornerRadius: 2 * s), with: .color(deep))
                top = 12
            case 2:   // Teacup: a bowl on a saucer, handle at the back.
                ctx.stroke(Path(ellipseIn: r(10, 20, 16, 16)), with: .color(deep), lineWidth: 4 * s)
                let cup = Path { path in
                    path.move(to: p(20, 16))
                    path.addLine(to: p(80, 16))
                    path.addQuadCurve(to: p(64, 44), control: p(80, 42))
                    path.addLine(to: p(36, 44))
                    path.addQuadCurve(to: p(20, 16), control: p(20, 42))
                }
                paintBody(cup)
                ctx.fill(Path(ellipseIn: r(20, 13, 60, 7)), with: .color(KitchenPalette.syrup.color))
                let saucer = Path(roundedRect: r(14, 43, 72, 4), cornerRadius: 2 * s)
                ctx.fill(saucer, with: white)
                ctx.stroke(saucer, with: outline, lineWidth: 1)
                top = 14
            case 3:   // Gravy Boat: a long low hull with a spout at the front and a handle at the back.
                let hull = Path { path in
                    path.move(to: p(12, 22))
                    path.addLine(to: p(78, 24))
                    path.addLine(to: p(96, 16))
                    path.addQuadCurve(to: p(70, 44), control: p(92, 42))
                    path.addLine(to: p(28, 44))
                    path.addQuadCurve(to: p(12, 22), control: p(12, 42))
                }
                paintBody(hull)
                ctx.stroke(Path { $0.addArc(center: p(14, 30), radius: 8 * s, startAngle: .degrees(100),
                                            endAngle: .degrees(260), clockwise: false) },
                           with: .color(deep), lineWidth: 3.5 * s)
                top = 22
            case 4:   // Butter Dish: a flat plate with a domed lid and a knob.
                let lid = Path { path in
                    path.move(to: p(18, 40))
                    path.addLine(to: p(18, 24))
                    path.addQuadCurve(to: p(82, 24), control: p(50, 6))
                    path.addLine(to: p(82, 40))
                    path.closeSubpath()
                }
                paintBody(lid)
                ctx.fill(Path(ellipseIn: r(45, 9, 10, 7)), with: white)
                let plate = Path(roundedRect: r(8, 39, 84, 6), cornerRadius: 3 * s)
                ctx.fill(plate, with: white)
                ctx.stroke(plate, with: outline, lineWidth: 1)
                top = 14
            default:  // Lunchbox: a chunky box with a carry handle.
                ctx.stroke(Path { path in
                    path.move(to: p(36, 18))
                    path.addLine(to: p(38, 8))
                    path.addLine(to: p(62, 8))
                    path.addLine(to: p(64, 18))
                }, with: .color(rubber), lineWidth: 3 * s)
                paintBody(Path(roundedRect: r(12, 16, 76, 30), cornerRadius: 5 * s))
                ctx.fill(Path(r(12.5, 27, 75, 3)), with: .color(deep))
                ctx.fill(Path(roundedRect: r(46, 25, 8, 6), cornerRadius: 1.5 * s), with: .color(steel))
                top = 16
            }

            // Topping in front of or on top of the body.
            switch build.topping {
            case 0:   // Cherry on top.
                ctx.stroke(Path { $0.move(to: p(52, top - 6)); $0.addQuadCurve(to: p(58, top - 16), control: p(52, top - 14)) },
                           with: .color(KitchenPalette.leaf.color), lineWidth: 1.6 * s)
                ctx.fill(Path(ellipseIn: r(45, top - 9, 11, 11)), with: .color(KitchenPalette.tomato.color))
                ctx.fill(Path(ellipseIn: r(47.5, top - 7, 3, 3)), with: .color(KitchenPalette.chalk.color.opacity(0.7)))
            case 3:   // Pot lid bumper at the front.
                let lid = Path(roundedRect: r(88, 18, 6, 30), cornerRadius: 3 * s)
                ctx.fill(lid, with: .color(brushed))
                ctx.stroke(lid, with: outline, lineWidth: 1)
                ctx.fill(Path(ellipseIn: r(93, 29, 5, 8)), with: .color(KitchenPalette.woodDark.color))
            default: break
            }

            // Two wheels.
            for x in [28.0, 72.0] {
                let wheel = r(x - 9, 41, 18, 18)
                switch build.wheels {
                case 1:   // Cookies with chocolate chips.
                    ctx.fill(Path(ellipseIn: wheel), with: .color(KitchenPalette.cookie.color))
                    for (dx, dy) in [(4.0, 5.0), (10.0, 4.0), (7.0, 11.0), (12.0, 10.0)] {
                        ctx.fill(Path(ellipseIn: r(x - 9 + dx, 41 + dy, 3, 3)),
                                 with: .color(KitchenPalette.chocolate.color))
                    }
                case 2:   // Meatballs.
                    ctx.fill(Path(ellipseIn: wheel), with: .color(HexColor(0x7A4630).color))
                    ctx.fill(Path(ellipseIn: r(x - 5, 44, 5, 4)), with: .color(KitchenPalette.chalk.color.opacity(0.25)))
                case 3:   // Donuts: a baked ring with pink icing.
                    ctx.fill(Path(ellipseIn: wheel), with: .color(KitchenPalette.crust.color))
                    ctx.fill(Path(ellipseIn: r(x - 8, 42, 16, 16)), with: .color(KitchenPalette.glazes[2].color))
                    ctx.fill(Path(ellipseIn: r(x - 4, 46, 8, 8)), with: .color(KitchenPalette.chocolate.color))
                default:  // Bottle caps.
                    ctx.fill(Path(ellipseIn: wheel), with: .color(KitchenPalette.tomato.color))
                    ctx.fill(Path(ellipseIn: r(x - 5, 45, 10, 10)), with: .color(steel))
                }
                ctx.stroke(Path(ellipseIn: wheel), with: outline, lineWidth: 1)
            }
        }
    }
}
#endif
