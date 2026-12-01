#if os(iOS)
import SwiftUI
import GameCore

// Shared view styles (docs/ART_DIRECTION.md 3-6, 9a), in the Game Box look: text roles in Bricolage Grotesque and
// Atkinson Hyperlegible, printed elevation (ink outline, hard offset shadow), card surfaces, printed icon tiles,
// section headers, chips, HUD glass, player marks, patterns and the 2D `toyFill` piece helper.

// MARK: - Typography

/// The type roles of the design system. Apply with `.textRole(_:)`; every role scales with Dynamic Type.
/// Display roles are Bricolage Grotesque, reading roles Atkinson Hyperlegible (`AppTypeface`); HUD roles stay the
/// system's rounded face, sized and spaced for the games.
///
///     Text("Games to play together").textRole(.display)
///     Text(info.title).textRole(.boxTitle)
///     Text("Players").textRole(.eyebrow)
///     Text("\(score)").textRole(.hudNumeral)
public enum TextRole: Sendable, CaseIterable {
    /// Bricolage ExtraBold `.largeTitle`: the one big moment (winner line, goal card).
    case displayLarge
    /// Bricolage ExtraBold `.title`: Home heading, game title on its detail sheet.
    case display
    /// Bricolage ExtraBold `.title3`: section headings, the lobby's game title.
    case displaySmall
    /// Bricolage condensed ExtraBold `.title`, in capitals: the title printed on a box lid. At accessibility sizes
    /// it switches to the regular width, in the title's own case, and wraps.
    case boxTitle
    /// Bricolage condensed ExtraBold `.headline`, in capitals: a box spine's title. Same accessibility fallback.
    case spineTitle
    /// Bricolage Bold `.headline`: card titles, player names.
    case cardTitle
    /// Bricolage ExtraBold `.title3`: big buttons.
    case bigButton
    /// Atkinson Bold `.subheadline`, monospaced digits: chips and pills.
    case chip
    /// Atkinson Bold `.caption`, monospaced digits: badges.
    case badge
    /// Atkinson Bold `.footnote` in `Ink.secondary`, sentence case: small labels over a value ("Playing as").
    case eyebrow
    /// Atkinson `.body`: rules, taglines.
    case body
    /// Atkinson `.subheadline` in `Ink.secondary`: footers, disabled reasons, secondary lines.
    case secondary
    /// Rounded `.title2` heavy, monospaced digits, numeric transition: HUD score, lap, timer.
    case hudNumeral
    /// Rounded `.largeTitle` heavy, monospaced digits: the HUD's single biggest number (race place).
    case hudNumeralLarge
    /// Rounded `.caption` semibold: the smallest HUD text (12 pt).
    case hudCaption
    /// 88 pt rounded black: the countdown, the only `.black` weight in the app.
    case countdown

    /// True for the big display roles (at most two per screen; never on controls, numbers, HUD or body).
    public var isDisplay: Bool { self == .displayLarge || self == .display || self == .displaySmall }
    /// True for the printed capitals of box lids and spines.
    public var isPrintedCaps: Bool { self == .boxTitle || self == .spineTitle }
}

private struct TextRoleModifier: ViewModifier {
    let role: TextRole
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        switch role {
        case .displayLarge: display(content, .largeTitle)
        case .display: display(content, .title)
        case .displaySmall: display(content, .title3)
        case .boxTitle: printedCaps(content, .title)
        case .spineTitle: printedCaps(content, .headline)
        case .cardTitle: content.font(.ktgDisplay(.headline, heavy: false))
        case .bigButton: content.font(.ktgDisplay(.title3))
        case .chip: content.font(.ktg(.subheadline, weight: .bold)).monospacedDigit()
        case .badge: content.font(.ktg(.caption, weight: .bold)).monospacedDigit()
        case .eyebrow:
            content.font(.ktg(.footnote, weight: .bold))
                .foregroundStyle(AppTheme.Ink.secondary)
        case .body: content.font(.ktg(.body))
        case .secondary: content.font(.ktg(.subheadline)).foregroundStyle(AppTheme.Ink.secondary)
        case .hudNumeral:
            content.font(.title2.weight(.heavy)).fontDesign(.rounded).monospacedDigit()
                .contentTransition(.numericText())
        case .hudNumeralLarge:
            content.font(.largeTitle.weight(.heavy)).fontDesign(.rounded).monospacedDigit()
                .contentTransition(.numericText())
        case .hudCaption: content.font(.caption.weight(.semibold)).fontDesign(.rounded)
        case .countdown:
            content.font(.system(size: 88, weight: .black, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText())
        }
    }

    private func display(_ content: Content, _ style: AppTypeface.TextStyle) -> some View {
        content.font(.ktgDisplay(style))
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
            .minimumScaleFactor(0.85)
    }

    /// Condensed capitals; at accessibility sizes the regular width in the text's own case, wrapping freely, so a
    /// long title stays readable rather than shrinking or truncating.
    @ViewBuilder
    private func printedCaps(_ content: Content, _ style: AppTypeface.TextStyle) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            content.font(.ktgDisplay(style))
        } else {
            content.font(.ktgDisplay(style, condensed: true))
                .textCase(.uppercase)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
    }
}

public extension View {
    /// Applies a design-system type role (font, and for some roles case and colour).
    func textRole(_ role: TextRole) -> some View { modifier(TextRoleModifier(role: role)) }
}

// MARK: - Elevation

private struct ElevationModifier: ViewModifier {
    let elevation: AppTheme.Elevation
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if let offset = elevation.printOffset {
            // The printed shadow: a hard, unblurred copy of the shape in ink, offset down and right. Flattened
            // first, or SwiftUI would shadow every layer (the text came out doubled).
            content.compositingGroup()
                .shadow(color: AppTheme.Shadow.print, radius: 0, x: offset.width, y: offset.height)
        } else {
            let layer = colorScheme == .dark ? nil : elevation.layers.first
            content.shadow(color: AppTheme.Shadow.warm.opacity(layer?.opacity ?? 0), radius: layer?.radius ?? 0,
                           y: layer?.y ?? 0)
        }
    }
}

public extension View {
    /// The printed hard shadow for `.resting` and `.lifted` (both modes); the soft warm contact shadow for 2D pieces
    /// on a table (`.contact`, light mode only).
    ///
    ///     card.elevation(.resting)      dragged.elevation(.lifted)      piece.elevation(.contact)
    func elevation(_ elevation: AppTheme.Elevation) -> some View { modifier(ElevationModifier(elevation: elevation)) }
}

// MARK: - Glaze finish

/// The glazed-crockery sheen for cards, icon tiles and 2D pieces: a white gradient over the top 35% (0.5 opacity in
/// light mode, 0.08 in dark) plus a 0.5 pt highlight along the top inner edge. No noise or grain.
///
///     tile.modifier(GlazeFinish(shape: Circle()))
///     card.glazeFinish(cornerRadius: AppTheme.Radius.card)
public struct GlazeFinish<S: InsettableShape>: ViewModifier {
    /// The shape the sheen is clipped to (the element's outline).
    public let shape: S
    @Environment(\.colorScheme) private var colorScheme

    /// Creates the finish for an element of this shape.
    public init(shape: S) { self.shape = shape }

    /// Adds the sheen.
    public func body(content: Content) -> some View {
        content.overlay {
            ZStack {
                shape.fill(LinearGradient(stops: [.init(color: .white.opacity(0.55), location: 0),
                                                  .init(color: .white.opacity(0), location: 0.35)],
                                          startPoint: .top, endPoint: .bottom))
                    .opacity(colorScheme == .dark ? 0.08 : 0.5)
                shape.inset(by: 0.75)
                    .stroke(LinearGradient(stops: [.init(color: .white.opacity(colorScheme == .dark ? 0.18 : 0.9), location: 0),
                                                   .init(color: .white.opacity(0), location: 0.2)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.5)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

public extension View {
    /// `GlazeFinish` in `shape`.
    func glazeFinish<S: InsettableShape>(_ shape: S) -> some View { modifier(GlazeFinish(shape: shape)) }
    /// `GlazeFinish` in a continuous rounded rectangle.
    func glazeFinish(cornerRadius: CGFloat) -> some View {
        modifier(GlazeFinish(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
    }
}

// MARK: - Card surface

public extension View {
    /// The printed card: `Surface.card` paper (or `Surface.raised`), a 2 pt ink outline and a hard printed shadow.
    /// Content is opaque; never glass. Pad the content yourself (12 inside a card). `glaze` adds the old crockery
    /// sheen, for game pieces that want it; shell cards are matte paper.
    ///
    ///     VStack { … }.padding(AppTheme.Spacing.s).cardSurface()
    ///     row.cardSurface(radius: AppTheme.Radius.tile, raised: isSelected)
    func cardSurface(radius: CGFloat = AppTheme.Radius.card, raised: Bool = false, glaze: Bool = false,
                     elevation: AppTheme.Elevation? = .resting) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(raised ? AppTheme.Surface.raised : AppTheme.Surface.card, in: shape)
            .modifier(OptionalGlaze(on: glaze, shape: shape))
            .overlay { shape.strokeBorder(AppTheme.Line.ink, lineWidth: elevation == nil ? AppTheme.Stroke.inkFine : AppTheme.Stroke.ink) }
            .modifier(OptionalElevation(elevation: elevation))
    }

    /// The printed outline and hard shadow on any shape that already has its own fill (box lids, spines, art).
    func printedEdge<S: InsettableShape>(_ shape: S, lineWidth: CGFloat = AppTheme.Stroke.ink,
                                         elevation: AppTheme.Elevation? = .resting) -> some View {
        self
            .clipShape(shape)
            .overlay { shape.strokeBorder(AppTheme.Line.ink, lineWidth: lineWidth) }
            .modifier(OptionalElevation(elevation: elevation))
    }

    /// The selected / "you" / your-turn outline: 2 pt in `color` (a player's deep colour), 2 pt outside the
    /// element. Pass nil for no outline.
    func selectionOutline(_ color: Color?, radius: CGFloat = AppTheme.Radius.card) -> some View {
        overlay {
            if let color {
                RoundedRectangle(cornerRadius: radius + AppTheme.Stroke.selectedOffset, style: .continuous)
                    .strokeBorder(color, lineWidth: AppTheme.Stroke.selected)
                    .padding(-(AppTheme.Stroke.selectedOffset + AppTheme.Stroke.selected))
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct OptionalGlaze<S: InsettableShape>: ViewModifier {
    let on: Bool
    let shape: S
    func body(content: Content) -> some View {
        if on { content.modifier(GlazeFinish(shape: shape)) } else { content }
    }
}

private struct OptionalElevation: ViewModifier {
    let elevation: AppTheme.Elevation?
    func body(content: Content) -> some View {
        if let elevation { content.elevation(elevation) } else { content }
    }
}

// MARK: - Icon tile

/// A printed icon tile: the symbol in its colour on a paper square with tight corners, a fine ink outline and a
/// small hard shadow, like a token punched from a game board. (Named for the saucer it replaced.)
///
///     SaucerTile(systemImage: info.symbol, tint: AppTheme.color(for: info))
public struct SaucerTile: View {
    /// The SF Symbol.
    public let systemImage: String
    /// The symbol colour (never a gradient).
    public let tint: Color
    /// Side in points.
    public let size: CGFloat

    /// Creates a tile.
    public init(systemImage: String, tint: Color, size: CGFloat = 56) {
        self.systemImage = systemImage
        self.tint = tint
        self.size = size
    }

    /// The view content.
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: max(AppTheme.Radius.tiny, size * 0.12), style: .continuous)
        Image(systemName: systemImage)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(AppTheme.Surface.card, in: shape)
            .background { shape.fill(AppTheme.Shadow.print).offset(x: 2, y: 2) }
            .overlay { shape.strokeBorder(AppTheme.Line.ink, lineWidth: AppTheme.Stroke.inkFine) }
            .accessibilityHidden(true)
    }
}

// MARK: - Section header and eyebrow

/// A Home-style section heading: optional eyebrow above a Bricolage `.title3` title, with an optional trailing
/// accessory (a "See all" button, a count). Counts as one of the screen's (max two) display moments.
///
///     SectionHeader("Play on a call", eyebrow: "Together")
///     SectionHeader("Card games") { Button("All") { … } }
public struct SectionHeader<Trailing: View>: View {
    /// The heading.
    public let title: String
    /// Small uppercase line above the title.
    public let eyebrow: String?
    /// Trailing accessory.
    public let trailing: Trailing

    /// Creates a header with a trailing accessory.
    public init(_ title: String, eyebrow: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.eyebrow = eyebrow
        self.trailing = trailing()
    }

    /// The view content.
    public var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: AppTheme.Spacing.s) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                if let eyebrow { Text(eyebrow).textRole(.eyebrow) }
                Text(title)
                    .textRole(.displaySmall)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            trailing
        }
    }
}

public extension SectionHeader where Trailing == EmptyView {
    /// Creates a header with no accessory.
    init(_ title: String, eyebrow: String? = nil) {
        self.init(title, eyebrow: eyebrow) { EmptyView() }
    }
}

// MARK: - Chips

/// A selectable chip: a printed tab with tight corners, ink text and a fine ink outline; selected is filled box red
/// with a readable label and a small hard shadow, and its symbol bounces once. At least 36 pt tall (44 pt hit area).
///
///     ChipButton("Cards", systemImage: "suit.spade.fill", isSelected: filter == .cards) { filter = .cards }
public struct ChipButton: View {
    /// The chip text.
    public let title: String
    /// Optional SF Symbol before the text.
    public let systemImage: String?
    /// Selected state.
    public let isSelected: Bool
    /// Selected fill (default box red). A deep colour, never a pastel.
    public let tint: Color
    /// Label on the selected fill (default reads on box red in both modes).
    public let selectedLabel: Color
    /// Tap action.
    public let action: () -> Void

    /// Creates a chip.
    public init(_ title: String, systemImage: String? = nil, isSelected: Bool, tint: Color = AppTheme.Accent.boxRed,
                selectedLabel: Color = AppTheme.Label.onBoxRed, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.isSelected = isSelected
        self.tint = tint
        self.selectedLabel = selectedLabel
        self.action = action
    }

    /// The view content.
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
        Button(action: action) {
            HStack(spacing: AppTheme.Spacing.xxs + 2) {
                if let systemImage {
                    Image(systemName: systemImage).symbolEffect(.bounce, value: isSelected)
                }
                Text(title)
            }
            .textRole(.chip)
            .foregroundStyle(isSelected ? selectedLabel : AppTheme.Ink.primary)
            .padding(.horizontal, AppTheme.Spacing.s)
            .frame(minHeight: 36)
            .background(isSelected ? tint : AppTheme.Surface.card, in: shape)
            .background {
                shape.fill(AppTheme.Shadow.print).offset(x: isSelected ? 2 : 0, y: isSelected ? 2 : 0)
            }
            .overlay { shape.strokeBorder(AppTheme.Line.ink, lineWidth: AppTheme.Stroke.inkFine) }
            .padding(.vertical, AppTheme.Spacing.xxs)
            // The 4 pt above and below count as part of the chip, so the hit area is 44 pt tall.
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .animation(AppTheme.Motion.state, value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - HUD glass

private struct HUDGlassModifier<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(tint ?? AppTheme.Surface.card, in: shape)
                .overlay { shape.stroke(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
        } else {
            content.glassEffect(glass, in: shape)
        }
    }

    private var glass: Glass {
        var g = Glass.regular
        if let tint { g = g.tint(tint) }
        return interactive ? g.interactive() : g
    }
}

public extension View {
    /// Liquid Glass for floating chrome (HUD capsules, toasts, the Start bar), with the Reduce Transparency
    /// fallback (`Surface.card` + hairline, or the tint as a solid fill). `interactive` for tappable glass;
    /// `tint` only for a deep colour (one primary action, a team half, an "about me" state), never pastels.
    /// Never on content, never glass on glass; wrap neighbours within 24 pt in `GlassEffectContainer(spacing: 12)`.
    func hudGlass<S: Shape>(in shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(HUDGlassModifier(shape: shape, interactive: interactive, tint: tint))
    }

    /// `hudGlass(in: .capsule, …)`.
    func hudGlass(interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(HUDGlassModifier(shape: Capsule(), interactive: interactive, tint: tint))
    }
}

/// A read-only HUD capsule: content padded on capsule glass (score, lap, status), or with `surface: .solid` on
/// the solid warm crockery surface that stays readable over a light 3D scene (use that in the kitchen games).
/// Keep at most five HUD groups on screen and nothing in the centre half of the play area.
///
///     HUDPill { Text("LAP").textRole(.eyebrow); Text("2 / 3").textRole(.hudNumeral) }
///     HUDPill(surface: .solid) { Text("No item").textRole(.hudCaption) }
public struct HUDPill<Content: View>: View {
    /// Optional deep tint (team half, "about me").
    public let tint: Color?
    /// Glass (the default) or solid.
    public let surface: HUDSurface
    /// The content.
    public let content: Content
    @Environment(\.self) private var environment

    /// Creates a pill.
    public init(tint: Color? = nil, surface: HUDSurface = .glass, @ViewBuilder content: () -> Content) {
        self.tint = tint
        self.surface = surface
        self.content = content()
    }

    /// The view content.
    public var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) { content }
            .foregroundStyle(label)
            .padding(.horizontal, AppTheme.Spacing.m)
            .padding(.vertical, AppTheme.Spacing.xs)
            .hudSurface(surface, in: Capsule(), tint: surface == .glass ? tint.map { $0.opacity(0.85) } : tint)
    }

    private var label: Color {
        guard let tint else { return AppTheme.Ink.primary }
        return surface == .solid ? Color.readableLabel(on: tint, in: environment) : .white
    }
}

/// The countdown numeral: ink with a 1 pt chalk outline and a warm shadow, no glass. The only `.black` weight.
///
///     CountdownNumeral("3")
public struct CountdownNumeral: View {
    /// The text ("3", "2", "1", "Go").
    public let text: String

    /// Creates the numeral.
    public init(_ text: String) { self.text = text }

    /// The view content.
    public var body: some View {
        let chalk = KitchenPalette.chalk.color
        ZStack {
            ForEach(0..<8, id: \.self) { k in
                let a = Double(k) * .pi / 4
                Text(text).textRole(.countdown).foregroundStyle(chalk)
                    .offset(x: cos(a), y: sin(a))
            }
            Text(text).textRole(.countdown).foregroundStyle(AppTheme.Ink.onFill)
        }
        .compositingGroup()
        .shadow(color: AppTheme.Shadow.warm.opacity(0.45), radius: 4, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }
}

// MARK: - Player marks

/// A player's shape mark (`PlayerTint.markSymbol(forIndex:)`) in their deep colour on a small cream disc, so
/// colour is never the only cue. 9-12 pt on avatars (bottom-trailing), larger in results.
///
///     PlayerMarkBadge(colorIndex: player.colorIndex, size: 12)
///     PlayerAvatarView(player: p).playerMark(colorIndex: p.colorIndex, avatarSize: 44)
public struct PlayerMarkBadge: View {
    /// Palette index.
    public let colorIndex: Int
    /// Diameter in points.
    public let size: CGFloat

    /// Creates a badge.
    public init(colorIndex: Int, size: CGFloat = 12) {
        self.colorIndex = colorIndex
        self.size = size
    }

    /// The view content.
    public var body: some View {
        Image(systemName: PlayerTint.markSymbol(forIndex: colorIndex))
            .font(.system(size: size * 0.6, weight: .bold))
            .foregroundStyle(Color(buttonPaletteIndex: colorIndex))
            .frame(width: size, height: size)
            .background(KitchenPalette.chalk.color, in: .circle)
            .overlay { Circle().strokeBorder(Color(buttonPaletteIndex: colorIndex).opacity(0.5), lineWidth: 0.5) }
            .accessibilityLabel(Text(PlayerTint.name(forIndex: colorIndex)))
    }
}

/// Just the mark symbol, for minimap dots, strips and Canvas-free places: `Image` of the mark in `color`.
public struct PlayerMarkSymbol: View {
    /// Palette index.
    public let colorIndex: Int
    /// Point size of the symbol.
    public let size: CGFloat
    /// Symbol colour (default: the player's deep colour).
    public let color: Color?

    /// Creates the symbol.
    public init(colorIndex: Int, size: CGFloat = 10, color: Color? = nil) {
        self.colorIndex = colorIndex
        self.size = size
        self.color = color
    }

    /// The view content.
    public var body: some View {
        Image(systemName: PlayerTint.markSymbol(forIndex: colorIndex))
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(color ?? Color(buttonPaletteIndex: colorIndex))
            .accessibilityLabel(Text(PlayerTint.name(forIndex: colorIndex)))
    }
}

public extension View {
    /// Overlays `PlayerMarkBadge` bottom-trailing on an avatar of `avatarSize` (badge about a quarter of it,
    /// clamped to 9-14 pt).
    func playerMark(colorIndex: Int, avatarSize: CGFloat) -> some View {
        overlay(alignment: .bottomTrailing) {
            if avatarSize >= 24 {
                PlayerMarkBadge(colorIndex: colorIndex, size: min(14, max(9, avatarSize * 0.27)))
                    .offset(x: avatarSize * 0.04, y: avatarSize * 0.04)
            }
        }
    }
}

// MARK: - Patterns

/// Gingham: thin checks of `check` at `opacity` (8-10%) over an optional base. Only as a large, low-contrast
/// background (never behind text smaller than `.headline`), one pattern per screen. Turns itself off (base only)
/// under Increase Contrast and Reduce Transparency.
///
///     GinghamPattern().ignoresSafeArea()
public struct GinghamPattern: View {
    /// Check colour.
    public var check: Color
    /// Base fill under the checks (nil = transparent).
    public var base: Color?
    /// Size of one check cell in points.
    public var cell: CGFloat
    /// Opacity of each band (overlaps are darker, like woven cloth).
    public var opacity: Double
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Creates the pattern.
    public init(check: Color = KitchenPalette.ginghamCheck.color, base: Color? = KitchenPalette.linen.color,
                cell: CGFloat = 22, opacity: Double = KitchenPalette.ginghamOpacity2D) {
        self.check = check
        self.base = base
        self.cell = cell
        self.opacity = opacity
    }

    /// The view content.
    public var body: some View {
        let showChecks = contrast != .increased && !reduceTransparency
        Canvas { context, size in
            if let base { context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base)) }
            guard showChecks, cell > 1 else { return }
            let band = check.opacity(opacity)
            var x: CGFloat = 0
            while x < size.width {
                context.fill(Path(CGRect(x: x, y: 0, width: cell, height: size.height)), with: .color(band))
                x += cell * 2
            }
            var y: CGFloat = 0
            while y < size.height {
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: cell)), with: .color(band))
                y += cell * 2
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 2D pieces

public extension GraphicsContext {
    /// Draws a 2D table piece as a lacquered toy: (1) a warm contact shadow offset down by `2 × lift` and blurred
    /// 3 pt, (2) the `colour` fill, (3) a white highlight fading over the top 40% (clipped to the piece), (4) a 1.5 pt
    /// edge in `deep`. Used by every 2D table game for pieces and tokens.
    ///
    ///     Canvas { ctx, _ in
    ///         ctx.toyFill(Path(ellipseIn: rect), colour: Color(paletteIndex: i), deep: Color(buttonPaletteIndex: i))
    ///     }
    func toyFill(_ path: Path, colour: Color, deep: Color, lift: CGFloat = 1) {
        if lift > 0 {
            var shadow = self
            shadow.addFilter(.blur(radius: 3))
            shadow.fill(path.offsetBy(dx: 0, dy: 2 * lift),
                        with: .color(DesignTokens.shadowWarm.color.opacity(AppTheme.Elevation.contact.layers[0].opacity)))
        }
        fill(path, with: .color(colour))
        let box = path.boundingRect
        if box.height > 0 {
            var gloss = self
            gloss.clip(to: path)
            let top = CGRect(x: box.minX, y: box.minY, width: box.width, height: box.height * 0.4)
            gloss.fill(Path(top), with: .linearGradient(Gradient(colors: [.white.opacity(0.35), .white.opacity(0)]),
                                                        startPoint: CGPoint(x: top.midX, y: top.minY),
                                                        endPoint: CGPoint(x: top.midX, y: top.maxY)))
        }
        stroke(path, with: .color(deep), style: StrokeStyle(lineWidth: AppTheme.Stroke.canvasOutline, lineJoin: .round))
    }

    /// `toyFill` in a player's bright and deep palette colours.
    func toyFill(_ path: Path, playerIndex: Int, lift: CGFloat = 1) {
        toyFill(path, colour: Color(paletteIndex: playerIndex), deep: Color(buttonPaletteIndex: playerIndex), lift: lift)
    }
}
#endif
