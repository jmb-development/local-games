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

/// The choices in the garage: the chips for each part slot (each with the picked part's blurb), the steering
/// scheme, and the other drivers' karts. Where there is height to spare (portrait, the "Swap parts" sheet) the chips
/// wrap onto as many rows as they need, so every part is in view. In the landscape vote screen's narrow garage each
/// slot is one row that scrolls sideways out to the panel's edge, fading there with a "more" arrow until its end.
struct KartGarageOptions: View {
    let context: GameViewContext<Racing>
    /// This phone's kart (`KartBuild.code`), shared with `RacingView` through `@AppStorage`.
    @Binding var savedBuild: Int
    /// Leave out the other drivers' karts (when space is short).
    var showsGrid = true
    /// Wrap the chips onto rows (true) or keep each slot on one sideways-scrolling row (false).
    var wrapsChips = true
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

    /// One slot: its name and the picked part's blurb (16 pt), then the chips (44 pt rows with their hit area).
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
            if wrapsChips {
                ChipFlow(spacing: 6, lineSpacing: 2) {
                    chips(slot, picked: picked, build: build)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        chips(slot, picked: picked, build: build)
                    }
                }
                .modifier(EdgeFadedScroller(inset: edgeInset))
            }
        }
    }

    @ViewBuilder
    private func chips(_ slot: KartPart.Slot, picked: KartPart, build: KartBuild) -> some View {
        ForEach(KartParts.parts(slot)) { part in
            ChipButton(part.name, systemImage: part.symbol, isSelected: part == picked,
                       tint: Color(buttonPaletteIndex: colorIndex),
                       selectedLabel: Color.readableLabel(onButtonPaletteIndex: colorIndex)) {
                pick(build.with(slot, part.index))
            }
            .accessibilityLabel(Text("\(part.name). \(part.blurb)"))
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
/// there, so a chip cut by the edge fades out instead of being sliced. While there is more to the right, a small
/// arrow sits in the fade (so the row plainly scrolls); it goes once the last chip is in view. At rest the first
/// chip lines up with the column; the trailing margin lets the last chip scroll fully clear of the fade and arrow.
private struct EdgeFadedScroller: ViewModifier {
    let inset: CGFloat
    /// Width of the trailing fade (it starts `fade - inset` inside the content column), wide enough for the arrow.
    private let fade: CGFloat = 44
    /// The arrow's disc.
    private let arrow: CGFloat = 24
    @State private var hasMore = false

    func body(content: Content) -> some View {
        content
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .contentMargins(.leading, inset, for: .scrollContent)
            .contentMargins(.trailing, fade, for: .scrollContent)
            // More to come while the content's far end is still past the visible edge (with or without the
            // trailing margin counted in `contentSize`, the end of the scroll always clears this).
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.x + geo.containerSize.width < geo.contentSize.width - 4
            } action: { _, more in
                hasMore = more
            }
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: inset)
                    Rectangle().fill(.black)
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: fade)
                }
            }
            .overlay(alignment: .trailing) {
                if hasMore {
                    // 24 pt disc, 6 pt in from the panel's edge: inside the 44 pt fade with 14 pt to spare.
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .frame(width: arrow, height: arrow)
                        .background(AppTheme.Surface.card, in: .circle)
                        .overlay { Circle().strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
                        .padding(.trailing, 6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .animation(AppTheme.Motion.state, value: hasMore)
            .padding(.horizontal, -inset)
    }
}

/// Lays chips out left to right, starting a new row when the next one would not fit (a chip wider than the row
/// gets the row's width). Rows are as tall as their tallest chip.
private struct ChipFlow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(width: bounds.width, subviews: subviews).frames
        for (subview, frame) in zip(subviews, frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width {
                size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
                size.width = min(size.width, width)
            }
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: y + rowHeight))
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

/// A side-on drawing of a kart (facing right) in a player's colours, drawn from the same parts as the 3D kart
/// (`KartModel`) in its own units: the deep-colour tray with rubber bumpers, a steel exhaust and the cream mark plate
/// at the back; rubber-tyred wheels (radius 4, axles at x = +-8.5) with the wheel part's hub, or the food itself as
/// the tyre; the kitchen body in lacquered toy paint (`toyFill`) with deep trims; the peg driver in a deep suit and a
/// cream helmet with a stripe of their colour behind a steering wheel; and the topping where the 3D kart has it
/// (cherry on the bonnet, spoon or whisk at the back, pot lid on the nose). Only shapes big enough to read at 40 pt.
///
/// The drawing box is the kart's own side elevation: height 0 (the ground) to 22.5 (the toast and spoon tops),
/// length from the back of the bumper (-16, or -21.5 with the whisk's loops) to the nose (15.5, or 18 with the pot
/// lid or the gravy boat's spout). It is scaled to fit and centred, so every build sits on the same ground line.
struct KartPreview: View {
    let build: KartBuild
    let colorIndex: Int

    var body: some View {
        let paint = Color(paletteIndex: colorIndex)
        let deep = Color(buttonPaletteIndex: colorIndex)
        let build = self.build
        Canvas { ctx, size in
            let x0: Double = build.topping == 2 ? -21.5 : -16
            let x1: Double = build.topping == 3 || build.body == 3 ? 18 : 15.5
            let y0 = -1.0, y1 = 22.5
            let w = Double(size.width), h = Double(size.height)
            let s = min(w / (x1 - x0), h / (y1 - y0))
            let ox = (w - (x1 - x0) * s) / 2, oy = (h - (y1 - y0) * s) / 2

            // Kart units (x forward, y up) to the canvas.
            func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + (x - x0) * s, y: oy + (y1 - y) * s) }
            func box(_ cx: Double, _ cy: Double, _ bw: Double, _ bh: Double) -> CGRect {
                CGRect(x: ox + (cx - bw / 2 - x0) * s, y: oy + (y1 - cy - bh / 2) * s, width: bw * s, height: bh * s)
            }
            func rbox(_ cx: Double, _ cy: Double, _ bw: Double, _ bh: Double, _ corner: Double) -> Path {
                Path(roundedRect: box(cx, cy, bw, bh), cornerRadius: corner * s, style: .continuous)
            }
            func disc(_ cx: Double, _ cy: Double, _ r: Double) -> Path { Path(ellipseIn: box(cx, cy, 2 * r, 2 * r)) }
            func oval(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) -> Path {
                Path(ellipseIn: box(cx, cy, 2 * rx, 2 * ry))
            }
            func line(_ points: [(Double, Double)]) -> Path {
                Path { p in p.addLines(points.map { pt($0.0, $0.1) }) }
            }
            /// An arc round (cx, cy) from `from` to `to` degrees (0 forward, 90 up).
            func arc(_ cx: Double, _ cy: Double, _ r: Double, _ from: Double, _ to: Double) -> Path {
                line((0...16).map { k in
                    let a = (from + (to - from) * Double(k) / 16) * .pi / 180
                    return (cx + r * cos(a), cy + r * sin(a))
                })
            }
            func ring(_ cx: Double, _ cy: Double, _ r: Double) -> Path { arc(cx, cy, r, 0, 360) }

            let hairline = max(0.75, 0.18 * s)
            let outline = GraphicsContext.Shading.color(KitchenPalette.contact.color.opacity(0.35))
            let rubber = GraphicsContext.Shading.color(KitchenPalette.rubber.color)
            let steel = GraphicsContext.Shading.color(KitchenPalette.steel.color)
            let brushed = GraphicsContext.Shading.color(KitchenPalette.steelBrushed.color)
            let ceramic = GraphicsContext.Shading.color(KitchenPalette.ceramic.color)
            let chalk = GraphicsContext.Shading.color(KitchenPalette.chalk.color)
            let deepInk = GraphicsContext.Shading.color(deep)
            func toy(_ path: Path) { ctx.toyFill(path, colour: paint, deep: deep, lift: 0) }
            func solid(_ path: Path, _ shading: GraphicsContext.Shading) {
                ctx.fill(path, with: shading)
                ctx.stroke(path, with: outline, lineWidth: hairline)
            }
            func rod(_ path: Path, _ shading: GraphicsContext.Shading, _ width: Double) {
                ctx.stroke(path, with: shading, style: StrokeStyle(lineWidth: width * s, lineCap: .round, lineJoin: .round))
            }

            // Where each body seats its driver and carries its topping (`KartModel.addBody`).
            typealias Spot = (cx: Double, hip: Double, bonnet: (Double, Double), rear: (Double, Double), wheel: Bool)
            let spot: Spot = switch build.body {
            case 1: (-4.6, 10.2, (10.2, 17.1), (-10, 17.1), false)
            case 2: (-0.6, 8.6, (6.9, 14.7), (-7.5, 14.7), true)
            case 3: (-2.4, 7.6, (7.5, 12.4), (-11.5, 12.4), true)
            case 4: (-4.4, 9.8, (9.8, 12.6), (-10.2, 13.0), true)
            default: (-2.6, 6.6, (7.2, 11.8), (-11, 11.8), true)
            }
            let cx = spot.cx, hip = spot.hip, bonnet = spot.bonnet, rear = spot.rear, hasWheel = spot.wheel

            // The kart's contact shadow on the table.
            ctx.fill(oval(0, -0.2, 15, 0.8), with: .color(KitchenPalette.contact.color.opacity(0.16)))

            // Toppings that stand behind the body.
            switch build.topping {
            case 1:   // Spoon Spoiler: a spoon standing up at the back, leaning back, bowl to the sky.
                rod(line([(rear.0 + 1.5, rear.1 - 0.6), (rear.0 - 1.5, rear.1 + 7.8)]), steel, 1.2)
                solid(oval(rear.0 - 1.6, rear.1 + 8.0, 2.8, 1.2), steel)
                ctx.fill(oval(rear.0 - 2.2, rear.1 + 8.4, 1.2, 0.35), with: .color(KitchenPalette.chalk.color.opacity(0.6)))
            case 2:   // Whisk Fan: a wooden handle lying back, the wire loops on its end.
                rod(line([(rear.0 + 3.4, rear.1 + 0.8), (rear.0 - 2.4, rear.1 + 2.4)]), .color(KitchenPalette.woodDark.color), 1.8)
                let wx = rear.0 - 2.4, wy = rear.1 + 3.4
                for ry in [2.5, 1.25] {
                    rod(oval(wx - 3.6, wy, 3.6, ry), steel, 0.56)
                }
                ctx.fill(disc(wx, wy, 0.7), with: steel)
            default: break
            }

            // Chassis: exhaust, rear panel with the cream mark plate, the tray, the bumpers.
            solid(rbox(-13.4, 6.4, 3.2, 1.9, 0.9), steel)
            ctx.fill(oval(-15.0, 6.4, 0.25, 0.6), with: rubber)
            ctx.fill(rbox(-13.0, 7.4, 1.4, 5.2, 0.6), with: deepInk)
            solid(rbox(-13.95, 7.6, 0.6, 4.8, 0.3), chalk)
            ctx.fill(rbox(0, 3.3, 25, 1.8, 0.8), with: deepInk)
            ctx.fill(rbox(13.4, 4.4, 2.6, 2.4, 1.1), with: rubber)
            ctx.fill(rbox(-13.4, 4.4, 2.4, 2.4, 1.0), with: rubber)

            // The parts of each body that sit behind its driver.
            switch build.body {
            case 1:   // Toaster: the slice of toast in the front slot, popping out of the top.
                solid(rbox(5.2, 18.3, 6.4, 6.6, 1.3), .color(KitchenPalette.crust.color))
                ctx.fill(rbox(5.2, 18.6, 5.0, 5.0, 1.0), with: .color(KitchenPalette.butter.color.opacity(0.35)))
            case 2:   // Teacup: the saucer and the handle at the back.
                let saucer = Path { p in
                    p.addLines([pt(-5, 4.2), pt(5, 4.2), pt(7.6, 5.3), pt(8, 5.8), pt(-8, 5.8), pt(-7.6, 5.3)])
                    p.closeSubpath()
                }
                solid(saucer, ceramic)
                rod(arc(-7.7, 10.6, 2.7, 70, 290), deepInk, 2.4)
                rod(arc(-7.7, 10.6, 2.7, 70, 290), .color(paint), 1.4)
            case 3:   // Gravy Boat: its foot, the spout at the front and the curled handle at the back.
                solid(rbox(0, 5.0, 8.4, 1.6, 0.5), ceramic)
                let spout = Path { p in
                    p.addLines([pt(9.0, 13.2), pt(11.2, 7.7), pt(17.1, 13.15)])
                    p.closeSubpath()
                }
                toy(spout)
                rod(arc(-13.0, 10.8, 3.0, 60, 300), deepInk, 1.9)
            case 4:   // Butter Dish: the plate, the pat of butter the driver sits on, the backrest.
                solid(rbox(0, 5.3, 24.5, 2.2, 1.0), ceramic)
                solid(rbox(-4.4, 8.1, 7.2, 3.4, 0.9), .color(KitchenPalette.butter.color))
                ctx.fill(rbox(-9.0, 12.6, 1.6, 6.4, 0.7), with: deepInk)
            default: break
            }

            // The peg driver: deep suit and shoulders, arms to the wheel, face under a cream helmet whose top is
            // striped in their colour.
            ctx.fill(rbox(cx, hip + 2.2, 4.6, 4.4, 0.6), with: deepInk)
            ctx.fill(oval(cx, hip + 4.4, 2.3, 1.6), with: deepInk)
            if hasWheel {
                rod(line([(cx + 0.3, hip + 4.3), (cx + 2.6, hip + 3.4), (cx + 4.0, hip + 4.6)]), deepInk, 1.5)
            }
            ctx.fill(disc(cx + 0.35, hip + 6.6, 1.9), with: .color(KitchenPalette.skin.color))
            let helmet = oval(cx - 0.25, hip + 7.0, 2.15, 1.98)
            solid(helmet, chalk)
            var stripe = ctx
            stripe.clip(to: helmet)
            stripe.fill(Path(box(cx - 0.25, hip + 8.6, 5, 1.0)), with: .color(paint))
            if hasWheel {
                // The ring faces up and back toward the driver: side-on it is a short tilted bar.
                let c = (cx + 4.6, hip + 4.9)
                rod(line([(c.0 - 1.3, c.1 - 1.4), (c.0 + 1.3, c.1 + 1.4)]), rubber, 0.85)
            }

            // The body itself, painted over the driver's lower half.
            switch build.body {
            case 1:   // Toaster: a tall rounded box, brushed top and foot trim, a lever and a dial on the side.
                toy(rbox(0.4, 10.45, 22, 12.5, 3.6))
                solid(rbox(0.4, 16.75, 18.5, 0.7, 0.35), brushed)
                solid(rbox(0.4, 5.2, 22.6, 1.3, 0.6), brushed)
                ctx.fill(rbox(-7, 12.5, 2.2, 1.6, 0.6), with: deepInk)
                ctx.fill(disc(3, 10, 1.2), with: deepInk)
            case 2:   // Teacup: the cup, tea showing at its rim.
                let cup = Path { p in
                    p.move(to: pt(-4.6, 5.1))
                    p.addLine(to: pt(4.6, 5.1))
                    p.addQuadCurve(to: pt(7.6, 14.7), control: pt(7.4, 6.6))
                    p.addLine(to: pt(-7.6, 14.7))
                    p.addQuadCurve(to: pt(-4.6, 5.1), control: pt(-7.4, 6.6))
                    p.closeSubpath()
                }
                toy(cup)
                ctx.fill(oval(0, 14.7, 7.0, 0.55), with: .color(KitchenPalette.syrup.color))
            case 3:   // Gravy Boat: a long low boat, gravy at its rim.
                let hull = Path { p in
                    p.move(to: pt(-7.2, 5.8))
                    p.addLine(to: pt(7.2, 5.8))
                    p.addQuadCurve(to: pt(12.8, 12.4), control: pt(12.6, 6.4))
                    p.addLine(to: pt(-12.8, 12.4))
                    p.addQuadCurve(to: pt(-7.2, 5.8), control: pt(-12.6, 6.4))
                    p.closeSubpath()
                }
                toy(hull)
                ctx.fill(oval(0, 12.4, 11.6, 0.55),
                         with: .color(KitchenPalette.chocolate.mixed(with: KitchenPalette.syrup, amount: 0.5).color))
            case 4:   // Butter Dish: the domed lid over the front, its deep rim and a cream knob.
                toy(rbox(5.2, 9.7, 12.5, 6.6, 3.0))
                ctx.fill(rbox(5.2, 6.9, 12.9, 1.0, 0.5), with: deepInk)
                solid(disc(5.2, 13.7, 1.8), ceramic)
            default:  // Lunchbox: a chunky box, the deep lid seam, a steel latch, the handle behind the driver.
                toy(rbox(0.6, 8.0, 22, 7.6, 2.2))
                ctx.fill(rbox(0.6, 9.6, 22.4, 1.2, 0.6), with: deepInk)
                solid(rbox(11.75, 9.6, 1.0, 2.8, 0.3), steel)
                rod(line([(-8.4, 11.6), (-8.4, 16.4)]), steel, 1.0)
                ctx.fill(disc(-8.4, 16.8, 0.95), with: rubber)
            }

            // Toppings in front.
            switch build.topping {
            case 0:   // Cherry on the bonnet, its stem leaning back.
                rod(line([(bonnet.0 + 0.2, bonnet.1 + 3.6), (bonnet.0 + 1.2, bonnet.1 + 6.4)]),
                    .color(KitchenPalette.leaf.color), 0.6)
                ctx.fill(disc(bonnet.0, bonnet.1 + 2.1, 2.4), with: .color(KitchenPalette.tomato.color))
                ctx.fill(oval(bonnet.0 - 0.8, bonnet.1 + 2.9, 0.7, 0.5), with: .color(KitchenPalette.chalk.color.opacity(0.7)))
            case 3:   // Pot Lid strapped to the nose, knob forward.
                solid(rbox(14.9, 7.4, 1.2, 14, 0.6), brushed)
                ctx.fill(oval(16.4, 7.4, 1.2, 1.5), with: .color(KitchenPalette.woodDark.color))
            default: break
            }

            // The near wheels.
            for x in [-8.5, 8.5] {
                let y = 4.0
                func tyre() {
                    ctx.fill(disc(x, y, 3.75), with: rubber)
                    // Ten tread blocks round the rim.
                    let gap = 2 * Double.pi * 3.85 / 10 - 1.3
                    ctx.stroke(ring(x, y, 3.85), with: rubber,
                               style: StrokeStyle(lineWidth: 0.55 * s, dash: [1.3 * s, gap * s]))
                }
                switch build.wheels {
                case 1:   // Cookies: a cookie hub with chocolate chips.
                    tyre()
                    ctx.fill(disc(x, y, 3.3), with: .color(KitchenPalette.cookie.color))
                    for (dx, dy) in [(1.4, 1.0), (-1.2, 1.6), (0.2, -1.7), (-1.7, -0.6)] {
                        ctx.fill(rbox(x + dx, y + dy, 0.95, 0.95, 0.2), with: .color(KitchenPalette.chocolate.color))
                    }
                case 2:   // Meatballs: the meatball is the tyre, herbs on it, a cream cap.
                    ctx.fill(disc(x, y, 4), with: .color(HexColor(0x7A4630).color))
                    for k in 0..<3 {
                        let a = Double(k) * 2.1 + 0.4
                        ctx.fill(oval(x + cos(a) * 2.6, y + sin(a) * 2.6, 0.7, 0.35), with: .color(KitchenPalette.leaf.color))
                    }
                    ctx.fill(disc(x, y, 1.3), with: ceramic)
                case 3:   // Donuts: a baked ring, pink icing, sprinkles, a steel hub in the hole.
                    rod(ring(x, y, 2.65), .color(KitchenPalette.crust.color), 2.7)
                    rod(ring(x, y, 2.65), .color(KitchenPalette.glazes[2].color), 2.0)
                    for k in 0..<5 {
                        let a = Double(k) * 1.3 + 0.2
                        let c = (x + cos(a) * 2.65, y + sin(a) * 2.65)
                        rod(line([(c.0 - 0.4 * cos(a * 2.3), c.1 - 0.4 * sin(a * 2.3)),
                                  (c.0 + 0.4 * cos(a * 2.3), c.1 + 0.4 * sin(a * 2.3))]), chalk, 0.3)
                    }
                    ctx.fill(disc(x, y, 1.35), with: steel)
                default:  // Bottle caps: a crimped tomato cap with a steel hub and lug nuts.
                    tyre()
                    let cap = GraphicsContext.Shading.color(KitchenPalette.tomato.color)
                    ctx.fill(disc(x, y, 2.9), with: cap)
                    let crimp = 2 * Double.pi * 3.0 / 9 - 1.0
                    ctx.stroke(ring(x, y, 3.0), with: cap, style: StrokeStyle(lineWidth: 0.8 * s, dash: [1.0 * s, crimp * s]))
                    ctx.fill(disc(x, y, 0.9), with: steel)
                    for k in 0..<3 {
                        let a = Double(k) / 3 * 2 * .pi
                        ctx.fill(disc(x + cos(a) * 1.75, y + sin(a) * 1.75, 0.45), with: steel)
                    }
                }
                ctx.stroke(disc(x, y, 4), with: outline, lineWidth: hairline)
            }
        }
    }
}
#endif
