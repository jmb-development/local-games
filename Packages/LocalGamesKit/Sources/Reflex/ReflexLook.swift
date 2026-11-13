#if os(iOS)
import SwiftUI
import UIKit
import GameCore
import AppUI

// MARK: - Warm Kitchen reaction table
//
// Every Reflex round is played on one object: a light wooden chopping board lying on the kitchen table. The
// micro-games are things set down on it: glazed ceramic tiles with a real edge that sink when pressed, a slate for
// sums and words, a big enamel signal for Green Light. The board and everything on it are world colours
// (`KitchenPalette`), so they stay the same in dark mode while the shell around them goes dark, like Hold'em's
// table. The board's grain is drawn once per size (a Canvas with no changing inputs).

enum ReflexLook {
    /// The board.
    static let board = KitchenPalette.woodLight
    /// The board's edge, seen at an angle below its top (gives it thickness).
    static let boardEdge = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.7)
    static let grain = KitchenPalette.woodDark

    /// Green Light's "wait": tomato enamel, chalk label 4.8:1.
    static let wait = KitchenPalette.tomato.mixed(with: KitchenPalette.contact, amount: 0.1)
    static let waitRim = KitchenPalette.tomato.mixed(with: KitchenPalette.contact, amount: 0.45)
    /// Green Light's "go": leaf green deepened so the chalk label reads (3.8:1, large heavy text).
    static let go = KitchenPalette.leaf.mixed(with: KitchenPalette.contact, amount: 0.3)
    static let goRim = KitchenPalette.leaf.mixed(with: KitchenPalette.contact, amount: 0.6)
    /// A lamp that is off.
    static let lampOff = KitchenPalette.rubber.mixed(with: KitchenPalette.chalk, amount: 0.12)

    /// The slate for sums and words, in a dark wooden frame.
    static let slate = KitchenPalette.rubber
    static let slateFrame = KitchenPalette.woodDark

    /// Plain ceramic tiles (Odd One Out) and their fired edge.
    static let tile = KitchenPalette.chalk
    static let tileEdge = KitchenPalette.stoneware.mixed(with: KitchenPalette.woodDark, amount: 0.25)

    /// Quick Math answer tiles: the four pastel glazes (set dressing, never player colours), ink numerals.
    static func answerGlaze(_ index: Int) -> HexColor {
        KitchenPalette.glazes[((index % KitchenPalette.glazes.count) + KitchenPalette.glazes.count) % KitchenPalette.glazes.count]
    }

    /// A palette colour as a glaze (Simon pads, Color Word swatches), its fired edge, and how it looks unlit.
    static func glaze(_ index: Int) -> HexColor { PlayerTint(index: index).hex }
    static func glazeEdge(_ index: Int) -> HexColor { PlayerTint(buttonIndex: index).hex.mixed(with: KitchenPalette.contact, amount: 0.25) }
    static func glazeUnlit(_ index: Int) -> HexColor { glaze(index).mixed(with: KitchenPalette.ceramic, amount: 0.5) }
    /// Color Word's inks and swatches: the lighter dark-mode shade, so purple and blue still read on the slate,
    /// and the same value on the swatch so the word and its answer match exactly.
    static func ink(_ index: Int) -> HexColor { PlayerTint(index: index, shade: .brightDark).hex }

    /// The warm contact shadow under things on the board (the board is a world, so it keeps its shadows in
    /// dark mode).
    static let contact = KitchenPalette.contact
}

// MARK: - Touch-down haptics

/// Haptics played on the touch itself, before anything is sent: a light tap for answers and pads (art direction:
/// `light` for my tap on a piece). At most one every `AppTheme.Motion.hapticGap`.
@MainActor
enum ReflexHaptics {
    private static let impact = UIImpactFeedbackGenerator(style: .light)
    private static let selection = UISelectionFeedbackGenerator()
    private static var lastAt: Double = 0

    /// Wakes the Taptic Engine so the first tap of a round has no start-up delay.
    static func prepare() {
        impact.prepare()
        selection.prepare()
    }

    /// My tap on an answer, a tile or the Green Light signal.
    static func tap() {
        guard due() else { return }
        impact.impactOccurred()
        impact.prepare()
    }

    /// A Simon pad or a Tap Frenzy tap.
    static func select() {
        guard due() else { return }
        selection.selectionChanged()
        selection.prepare()
    }

    private static func due() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastAt >= AppTheme.Motion.hapticGap else { return false }
        lastAt = now
        return true
    }
}

// MARK: - The board

/// The wooden board every phase sits on: grain, a lit top-left, a darker end-grain edge underneath and a soft warm
/// shadow on the table. Content is padded 12 pt inside it.
struct ReflexBoard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(AppTheme.Spacing.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { ReflexBoardSurface() }
    }
}

/// The board itself, drawn once per size.
struct ReflexBoardSurface: View {
    static let radius = AppTheme.Radius.card
    /// How much of the board's edge shows below its top.
    static let thickness: CGFloat = 7

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        ZStack {
            shape.fill(ReflexLook.boardEdge.color)
                .offset(y: Self.thickness)
                .shadow(color: ReflexLook.contact.color.opacity(0.28), radius: 10, y: 8)
            ReflexGrain()
                .clipShape(shape)
                .overlay {
                    // A lit bevel along the top edge, a shaded one along the bottom.
                    shape.strokeBorder(LinearGradient(colors: [KitchenPalette.woodRaw.color.opacity(0.9),
                                                               ReflexLook.boardEdge.color.opacity(0.5)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 2)
                }
        }
        .padding(.bottom, Self.thickness)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Long, slow grain down the board, a little window light from the top left and darker ends.
private struct ReflexGrain: View {
    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [ReflexLook.board.mixed(with: KitchenPalette.woodRaw, amount: 0.18).color,
                                  ReflexLook.board.color,
                                  ReflexLook.board.mixed(with: ReflexLook.boardEdge, amount: 0.22).color]),
                startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: size.width * 0.4, y: size.height)))
            // Grain runs along the board's length.
            let alongX = size.width > size.height
            let length = alongX ? size.width : size.height
            let across = alongX ? size.height : size.width
            let spacing: CGFloat = 9
            var k = 0
            var c: CGFloat = 4
            while c < across {
                let phase = Double(k) * 1.73
                var line = Path()
                var t: CGFloat = -10
                var first = true
                while t <= length + 12 {
                    let wave = sin(Double(t) / 90 + phase) * 2.2 + sin(Double(t) / 31 + phase * 1.9) * 0.6
                    let p = alongX ? CGPoint(x: t, y: c + CGFloat(wave)) : CGPoint(x: c + CGFloat(wave), y: t)
                    if first { line.move(to: p); first = false } else { line.addLine(to: p) }
                    t += 14
                }
                let strong = k % 4 == 0
                ctx.stroke(line, with: .color(ReflexLook.grain.color.opacity(strong ? 0.15 : 0.07)),
                           lineWidth: strong ? 1.1 : 0.7)
                c += spacing + CGFloat((k * 5) % 7)
                k += 1
            }
            // Window light on the top left, and the ends of the board a touch darker.
            ctx.fill(Path(rect), with: .radialGradient(
                Gradient(colors: [KitchenPalette.window.color.opacity(0.28), KitchenPalette.window.color.opacity(0)]),
                center: CGPoint(x: size.width * 0.2, y: size.height * 0.12), startRadius: 0,
                endRadius: max(size.width, size.height) * 0.7))
            ctx.fill(Path(rect), with: .linearGradient(
                Gradient(stops: [.init(color: ReflexLook.grain.color.opacity(0.10), location: 0),
                                 .init(color: ReflexLook.grain.color.opacity(0), location: 0.08),
                                 .init(color: ReflexLook.grain.color.opacity(0), location: 0.92),
                                 .init(color: ReflexLook.grain.color.opacity(0.12), location: 1)]),
                startPoint: .zero, endPoint: alongX ? CGPoint(x: size.width, y: 0) : CGPoint(x: 0, y: size.height)))
        }
    }
}

// MARK: - Ceramic tiles

/// A glazed ceramic piece with a real edge: the face sits `lift` points above its fired edge and sinks onto it
/// the instant it is pressed (no animation on the way down, so the touch shows in the same frame), then springs
/// back with `setDown`. A warm contact shadow sits under the edge.
///
///     ReflexTile(fill: ReflexLook.tile.color, edge: ReflexLook.tileEdge.color, shape: RoundedRectangle(...),
///                pressed: isDown) { Image(systemName: "star.fill") }
struct ReflexTile<S: InsettableShape, Label: View>: View {
    let fill: Color
    let edge: Color
    let shape: S
    let pressed: Bool
    var lift: CGFloat = 5
    let label: Label

    init(fill: Color, edge: Color, shape: S, pressed: Bool, lift: CGFloat = 5, @ViewBuilder label: () -> Label) {
        self.fill = fill
        self.edge = edge
        self.shape = shape
        self.pressed = pressed
        self.lift = lift
        self.label = label()
    }

    var body: some View {
        label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(fill, in: shape)
            .modifier(GlazeFinish(shape: shape))
            .overlay { shape.strokeBorder(edge.opacity(0.6), lineWidth: AppTheme.Stroke.hairline) }
            .offset(y: pressed ? lift * 0.8 : 0)
            .background {
                shape.fill(edge)
                    .offset(y: lift)
                    .shadow(color: ReflexLook.contact.color.opacity(pressed ? 0.16 : 0.26),
                            radius: pressed ? 1.5 : 3, y: pressed ? 1 : 2)
            }
            .padding(.bottom, lift)
            .animation(pressed ? nil : AppTheme.Motion.setDown, value: pressed)
    }
}

/// A small verdict disc for a picked piece: a sage check or a tomato cross (shape and colour).
struct ReflexVerdictBadge: View {
    let correct: Bool
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: correct ? "checkmark" : "xmark")
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(correct ? AppTheme.Label.onSage : AppTheme.Label.onTomato)
            .frame(width: size, height: size)
            .background(correct ? AppTheme.Accent.sage : AppTheme.Accent.tomato, in: .circle)
            .overlay { Circle().strokeBorder(KitchenPalette.chalk.color, lineWidth: 1.5) }
            .shadow(color: ReflexLook.contact.color.opacity(0.25), radius: 2, y: 1)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .accessibilityLabel(Text(correct ? "Correct" : "Wrong"))
    }
}

// MARK: - Slate and tag

/// A small slate in a dark wooden frame, for the sum and the color word: chalk-dust light on dark, so every
/// ink color reads.
struct ReflexSlate<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let inner = RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
        let outer = RoundedRectangle(cornerRadius: AppTheme.Radius.small + 6, style: .continuous)
        content
            .padding(.horizontal, AppTheme.Spacing.l)
            .padding(.vertical, AppTheme.Spacing.m)
            .frame(maxWidth: .infinity)
            .background {
                inner.fill(RadialGradient(colors: [ReflexLook.slate.mixed(with: KitchenPalette.chalk, amount: 0.07).color,
                                                   ReflexLook.slate.color],
                                          center: .topLeading, startRadius: 0, endRadius: 360))
            }
            .padding(6)
            .background(ReflexLook.slateFrame.color, in: outer)
            .overlay {
                outer.strokeBorder(LinearGradient(colors: [KitchenPalette.woodLight.color.opacity(0.7), .clear],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .shadow(color: ReflexLook.contact.color.opacity(0.3), radius: 4, y: 3)
    }
}

/// A cream tag laid on the board for a prompt or caption: chalk card, ink text (fixed world colours, so it reads
/// on the wood in either mode).
struct ReflexTag: View {
    let text: String
    var systemImage: String?

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            if let systemImage { Image(systemName: systemImage).accessibilityHidden(true) }
            SwapText(text)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.onFill)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(minHeight: 36)
        .background(KitchenPalette.chalk.color, in: .capsule)
        .overlay { Capsule().strokeBorder(ReflexLook.tileEdge.color.opacity(0.5), lineWidth: AppTheme.Stroke.hairline) }
        .shadow(color: ReflexLook.contact.color.opacity(0.22), radius: 2, y: 2)
    }
}

// MARK: - Shapes

/// A regular octagon (Green Light's "wait" signal: the shape says stop as well as the colour and the word).
struct OctagonShape: InsettableShape {
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height) - inset * 2
        guard side > 0 else { return Path() }
        let box = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        // A regular octagon: each corner cut is side / (2 + √2), about 0.29 of the side.
        let c = side / (2 + sqrt(2))
        var path = Path()
        path.move(to: CGPoint(x: box.minX + c, y: box.minY))
        path.addLine(to: CGPoint(x: box.maxX - c, y: box.minY))
        path.addLine(to: CGPoint(x: box.maxX, y: box.minY + c))
        path.addLine(to: CGPoint(x: box.maxX, y: box.maxY - c))
        path.addLine(to: CGPoint(x: box.maxX - c, y: box.maxY))
        path.addLine(to: CGPoint(x: box.minX + c, y: box.maxY))
        path.addLine(to: CGPoint(x: box.minX, y: box.maxY - c))
        path.addLine(to: CGPoint(x: box.minX, y: box.minY + c))
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> OctagonShape {
        var shape = self
        shape.inset += amount
        return shape
    }
}
#endif
