import Foundation
import GameCore

// The "Game Box" design system (over the Warm Kitchen worlds): the raw token values (docs/ART_DIRECTION.md). Everything in this file is
// platform independent so the numbers and the contrast maths are unit-tested; the SwiftUI `Color`s, fonts,
// animations and modifiers built from them live in `Theme.swift` and `KitchenStyle.swift` (iOS only), and the 3D
// kit in `Kitchen/`.

/// An sRGB colour written as a 24-bit hex number (`HexColor(0xF6EFE3)`), with WCAG luminance and contrast maths.
/// On iOS use `.color` (SwiftUI) or `.uiColor` (UIKit / RealityKit).
public struct HexColor: Hashable, Sendable {
    /// The colour as 0xRRGGBB.
    public let rgb: UInt32

    /// A colour from 0xRRGGBB.
    public init(_ rgb: UInt32) { self.rgb = rgb & 0xFFFFFF }

    /// The nearest hex colour to RGB components in 0...1 (clamped).
    public init(red: Double, green: Double, blue: Double) {
        func byte(_ v: Double) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        rgb = byte(red) << 16 | byte(green) << 8 | byte(blue)
    }

    /// Red, 0...1.
    public var red: Double { Double(rgb >> 16 & 0xFF) / 255 }
    /// Green, 0...1.
    public var green: Double { Double(rgb >> 8 & 0xFF) / 255 }
    /// Blue, 0...1.
    public var blue: Double { Double(rgb & 0xFF) / 255 }

    /// WCAG relative luminance (0 = black, 1 = white).
    public var luminance: Double { PlayerTint(red: red, green: green, blue: blue).luminance }

    /// WCAG contrast ratio with `other`, 1...21.
    public func contrast(with other: HexColor) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// This colour moved `amount` (0...1) of the way toward `other`, in sRGB. Used for haze
    /// (`tinted(towardHorizon:)`) and for warming a sky.
    public func mixed(with other: HexColor, amount: Double) -> HexColor {
        let t = min(max(amount, 0), 1)
        return HexColor(red: red + (other.red - red) * t, green: green + (other.green - green) * t,
                        blue: blue + (other.blue - blue) * t)
    }

    /// A prop colour hazed toward the 3D backdrop: `distanceFraction` is the prop's distance over the camera's far
    /// distance. Nothing changes below 0.6; beyond it the colour lerps up to 35% toward `KitchenPalette.wall`.
    public func tinted(towardHorizon distanceFraction: Double) -> HexColor {
        let t = min(max((distanceFraction - 0.6) / 0.4, 0), 1) * 0.35
        return mixed(with: KitchenPalette.wall, amount: t)
    }

    /// The colour as `PlayerTint` (plain RGB).
    public var tint: PlayerTint { PlayerTint(red: red, green: green, blue: blue) }

    /// "#RRGGBB".
    public var hexString: String { String(format: "#%06X", rgb) }

    /// Pure white. Labels on deep fills only; never in a 3D world (use `KitchenPalette.chalk`).
    public static let white = HexColor(0xFFFFFF)
}

/// A light/dark pair for the SwiftUI shell, with an optional Increase Contrast override for each.
public struct ThemeColor: Hashable, Sendable {
    /// Light-mode value.
    public let light: HexColor
    /// Dark-mode value ("the same kitchen with the lamp on").
    public let dark: HexColor
    /// Light-mode value under Increase Contrast (nil = `light`).
    public let lightHighContrast: HexColor?
    /// Dark-mode value under Increase Contrast (nil = `dark`).
    public let darkHighContrast: HexColor?

    /// Creates a pair.
    public init(_ light: UInt32, _ dark: UInt32, highContrast: (light: UInt32, dark: UInt32)? = nil) {
        self.light = HexColor(light)
        self.dark = HexColor(dark)
        lightHighContrast = highContrast.map { HexColor($0.light) }
        darkHighContrast = highContrast.map { HexColor($0.dark) }
    }

    /// The value for a colour scheme and contrast setting.
    public func resolved(dark isDark: Bool, highContrast: Bool = false) -> HexColor {
        if isDark { return highContrast ? (darkHighContrast ?? dark) : dark }
        return highContrast ? (lightHighContrast ?? light) : light
    }
}

/// The shell's raw colour values ("Game Box": printed board-game boxes on a kraft cardboard shelf; dark mode is the
/// same boxes on a navy games-cupboard board, not an inverted kraft). On iOS use the `Color` versions:
/// `AppTheme.Surface.base`, `AppTheme.Ink.primary`…
public enum DesignTokens {
    /// Backgrounds, from the screen up.
    public enum Surface {
        /// Screen background: kraft cardboard (light), navy cupboard board (dark).
        public static let base = ThemeColor(0xD6B587, 0x1A2030)
        /// Cards, box lids, list rows, panels: printed paper.
        public static let card = ThemeColor(0xFFFDF7, 0x252D40)
        /// Selected card, popovers, tiles on a card. In dark mode this is how a selected card shows.
        public static let raised = ThemeColor(0xFFF6E6, 0x2F3850)
        /// Chips, pills, inactive segments, wells, empty seats.
        public static let oat = ThemeColor(0xF0E2C8, 0x38425C)
        /// The lobby's seat tray: the punched cardboard insert of a game box.
        public static let tray = ThemeColor(0xC9A26E, 0x141927)
        /// A punched slot in the tray, darker than it.
        public static let traySlot = ThemeColor(0xA9834F, 0x0E121C)
    }

    /// Strokes.
    public enum Line {
        /// 1 pt separators inside a card. Darkens to `Ink.tertiary` under Increase Contrast.
        public static let hairline = ThemeColor(0xD9C8A8, 0x434E68, highContrast: (0x6B5A45, 0x8D97AD))
        /// The printed outline round every card, lid, button and chip (`AppTheme.Stroke.ink`), and the colour of
        /// the hard offset shadow under it. Ink in light mode; a deeper navy than the board in dark mode.
        public static let ink = ThemeColor(0x1D1A17, 0x0B0E16)
    }

    /// Text and symbols.
    public enum Ink {
        /// Body text (at least 7:1 on every surface).
        public static let primary = ThemeColor(0x1D1A17, 0xF3EDE1)
        /// Secondary text (4.5:1 on kraft and every card). Becomes `primary` under Increase Contrast.
        public static let secondary = ThemeColor(0x4A3B2C, 0xC3CAD9, highContrast: (0x1D1A17, 0xF3EDE1))
        /// Captions and disabled text only; never body copy.
        public static let tertiary = ThemeColor(0x6B5A45, 0x8D97AD)
    }

    /// The printed stamp: a solid block with a knocked-out label (numbered steps, the Home logo). Ink on paper in
    /// light mode; cream on navy in dark mode, so it stays the strongest mark on the screen.
    public enum Stamp {
        /// The block.
        public static let fill = ThemeColor(0x1D1A17, 0xF3EDE1)
        /// The label on it.
        public static let label = ThemeColor(0xFFFDF7, 0x1A2030)
    }

    /// The base of the soft contact shadow under 2D pieces on a table (light mode only). Cards, lids and buttons
    /// use the hard printed shadow in `Line.ink` instead (`AppTheme.Elevation.printOffset`).
    public static let shadowWarm = HexColor(0x5A3A22)

    /// Brand accents. Never player colours.
    public enum Accent {
        /// App accent and AccentColor: box red. Host, Start, the selected chip. White label in light, ink in dark.
        public static let boxRed = ThemeColor(0xCF3A24, 0xF2735C)
        /// Ready, success, "Play on the call": baize green.
        public static let sage = ThemeColor(0x2F7D4F, 0x7CC593)
        /// Current-turn glow, winner, featured badge: yolk. Fill only, ink text.
        public static let butter = ThemeColor(0xF2B632, 0xF2B632)
        /// Info, ice / frost effects. Fill only, ink text.
        public static let duckEgg = ThemeColor(0x7FB7BE, 0x7FB7BE)
        /// Destructive actions and errors.
        public static let tomato = ThemeColor(0xB3261E, 0xF07A6A)
    }

    /// True when a label on `fill` should be `Ink.primary` (light) rather than white: whichever has more contrast.
    public static func prefersInkLabel(on fill: HexColor) -> Bool {
        fill.contrast(with: Ink.primary.light) > fill.contrast(with: .white)
    }

    /// The label colour (white or light-mode `Ink.primary`) for text on `fill`.
    public static func label(on fill: HexColor) -> HexColor { prefersInkLabel(on: fill) ? Ink.primary.light : .white }
}

/// The fixed printing colours of the Game Box art (`BoxArt`, the intro's panels): flat, saturated fields with ink
/// outlines, the same in light and dark mode, like a printed box. Never player colours on their own: a game's art
/// has its own field so players still own their colours in play.
public enum BoxPalette {
    /// Ink outlines and marks.
    public static let ink = HexColor(0x1D1A17)
    /// Printed cream (paper on the art, track bands, chalk lines).
    public static let paper = HexColor(0xFFF7E8)
    /// Racing's field, and red details.
    public static let red = HexColor(0xE0442E)
    /// Bumper Pan's field, gingham checks, a blue kart.
    public static let cobalt = HexColor(0x2E5FA6)
    /// Placemat Party's field, a yellow kart, a pea.
    public static let yolk = HexColor(0xF2B632)
    /// Spoon Ball's tablecloth field.
    public static let baize = HexColor(0x2F7D4F)
    /// Splat Pack's field.
    public static let pea = HexColor(0x7DBA3A)
    /// A pea, darker than the field.
    public static let peaDeep = HexColor(0x4E9A2A)
    /// A splat.
    public static let peaLight = HexColor(0xA6D86A)
    /// Pawns.
    public static let plum = HexColor(0x653399)
    /// Pawns.
    public static let teal = HexColor(0x1D8C97)
    /// The pan's floor.
    public static let panFloor = HexColor(0x45423F)
    /// The intro pages' panels, one per page.
    public static let introPanels: [HexColor] = [cobalt, baize, yolk]
}

/// Fixed colours of the kitchen worlds (3D scenes and 2D tables). Never switch with dark mode. No pure white or
/// black in any world: white is `chalk`, black is `rubber`.
public enum KitchenPalette {
    /// Tablecloth linen.
    public static let linen = HexColor(0xF4ECDD)
    /// Blue gingham check (the default cloth check).
    public static let ginghamBlue = HexColor(0x2E5FA6)
    /// Red gingham check.
    public static let ginghamRed = HexColor(0xD8402E)
    /// The default gingham check colour (`ginghamBlue`).
    public static let ginghamCheck = ginghamBlue
    /// Opacity of the check over linen in 2D (Canvas, SwiftUI).
    public static let ginghamOpacity2D = 0.10
    /// Opacity of the check over linen in a 3D cloth texture.
    public static let ginghamOpacity3D = 0.55
    /// Light wood: boards, spoons.
    public static let woodLight = HexColor(0xC08A5A)
    /// Dark wood: rims, handles, table edges.
    public static let woodDark = HexColor(0x8A5A36)
    /// Raw / end-grain wood.
    public static let woodRaw = HexColor(0xDCC3A0)
    /// Cream crockery.
    public static let ceramic = HexColor(0xF7F0E4)
    /// Pastel glazes for crockery: yellow, blue, pink, green. Never a player colour at full saturation.
    public static let glazes: [HexColor] = [HexColor(0xF2C14E), HexColor(0x7FB2E8), HexColor(0xF4A3B8), HexColor(0x9ED8B4)]
    /// Polished steel (cutlery, pans).
    public static let steel = HexColor(0xD9DCE0)
    /// Brushed steel (toaster shells).
    public static let steelBrushed = HexColor(0xC8CBD0)
    /// Unglazed stoneware (foot rings).
    public static let stoneware = HexColor(0xE8DCCB)
    /// Terracotta pots.
    public static let terracottaPot = HexColor(0xC9714F)
    /// 3D backdrop at the horizon.
    public static let wall = HexColor(0xF3E6D2)
    /// 3D backdrop overhead.
    public static let wallZenith = HexColor(0xE9D6BC)
    /// Chalk lines, pads, rings, decals; the "white" of every world.
    public static let chalk = HexColor(0xFBF8F2)
    /// Contact shadows under pieces (at about 0.22 opacity).
    public static let contact = HexColor(0x3A2618)
    /// Tomato.
    public static let tomato = HexColor(0xD8402E)
    /// Leaves, stems, herbs.
    public static let leaf = HexColor(0x79B54A)
    /// Butter.
    public static let butter = HexColor(0xF6D66B)
    /// Bread crust.
    public static let crust = HexColor(0xC98A45)
    /// Cookie.
    public static let cookie = HexColor(0xD49A55)
    /// Syrup and jam.
    public static let syrup = HexColor(0xA5621E)
    /// Chocolate chips, coffee.
    public static let chocolate = HexColor(0x4A2C1C)
    /// Tyres and dot eyes; the "black" of every world.
    public static let rubber = HexColor(0x2C2623)
    /// Cast-iron pan (Bumper Pan).
    public static let castIron = HexColor(0x2E2D2C)
    /// Hold'em's felt (the one table exception).
    public static let felt = HexColor(0x2F6B4F)
    /// Playing-card stock.
    public static let cardStock = HexColor(0xFFFDF8)
    /// Clear glass (jars, windscreens), used at 0.35 opacity.
    public static let glass = HexColor(0xE9F2F2)
    /// Figurine head colour when no avatar skin is given.
    public static let skin = HexColor(0xF5D9B8)
    /// Key light colour (warm window light).
    public static let keyLight = HexColor(0xFFE6C4)
    /// Fill light colour (cool bounce).
    public static let fillLight = HexColor(0xD7E3F2)
    /// The bright window patch in the generated environment light.
    public static let window = HexColor(0xFFF3DD)
    /// The warm table bounce at the bottom of the generated environment light.
    public static let tableBounce = HexColor(0x8A6A4E)
    /// What outdoor Racing skies are warmed toward (by 10%).
    public static let skyWarmth = HexColor(0xFFE0B8)

    // MARK: The room (`KitchenRoom`)

    /// Painted wall cabinets: a muted sage, quieter than any player colour.
    public static let cabinet = HexColor(0xB7C2A8)
    /// Cream painted cabinets (the alternative).
    public static let cabinetCream = HexColor(0xEFE6D5)
    /// Plastered wall above the backsplash.
    public static let plaster = HexColor(0xF1E4CF)
    /// Backsplash tile grout.
    public static let grout = HexColor(0xD9C7AE)
    /// Pale stone worktop and its darker fleck.
    public static let stone = HexColor(0xE7E0D4)
    public static let stoneFleck = HexColor(0xB4A896)
    /// The sky seen through the window: a pale warm duck-egg.
    public static let windowSky = HexColor(0xDDEBE6)
}

/// One side of a two-team game: colours plus the non-colour cue that tells the teams apart.
public struct TeamStyle: Hashable, Sendable {
    /// Spoken / shown team name ("Mint").
    public let name: String
    /// Figure paint, goal mugs, HUD halves.
    public let bright: HexColor
    /// Bases, trims and filled controls (white label unless `bright` is yellow-ish).
    public let deep: HexColor
    /// The required extra cue: a cream (`KitchenPalette.ceramic`) band on this team's figures (collar or torso).
    public let hasCreamBand: Bool
    /// SF Symbol shown next to the team name in the HUD and results.
    public let markSymbol: String

    /// A darker fill for this team's own 2D controls and marks, where `deep` is too light for a white label at
    /// 4.5:1 (nil: the controls use `deep`). Only the 2D shell uses it; the figurines, bases and rings keep `deep`,
    /// which stays clearly lighter or darker than the other team's.
    public var controlFill: HexColor? = nil

    /// White or ink, whichever reads better on `deep` (at least 3:1, for the heavy HUD numerals).
    public var label: HexColor { DesignTokens.label(on: deep) }
    /// The fill of this team's filled controls (action discs) and of its mark on a chalk disc.
    public var control: HexColor { controlFill ?? deep }
    /// White or ink, whichever reads better on `control`.
    public var controlLabel: HexColor { DesignTokens.label(on: control) }
}

/// Team colours: one app-wide convention for two-team games (see `TeamStyle`).
public enum TeamColor {
    /// Table Kickabout team A.
    public static let mint = HexColor(0x34BFCB)
    /// Table Kickabout team B (same yellow as palette index 3).
    public static let mustard = HexColor(0xF9BD1F)
    /// Spoon Ball team A (same red as palette index 0).
    public static let tomato = HexColor(0xDB3B36)
    /// Spoon Ball team B. A team-only colour, never a player colour.
    public static let basil = HexColor(0x7BCB6E)

    /// Table Kickabout: Mint (solid) and Mustard (cream collar band).
    public static let kickabout: [TeamStyle] = [
        TeamStyle(name: "Mint", bright: mint, deep: HexColor(0x1D8C97), hasCreamBand: false, markSymbol: "circle.fill"),
        TeamStyle(name: "Mustard", bright: mustard, deep: HexColor(0xD9A520), hasCreamBand: true, markSymbol: "square.fill"),
    ]
    /// Spoon Ball: Tomatoes (solid) and Basils (cream torso band). The deeps stay apart in lightness (1.6:1) and
    /// for red-blind eyes; both teams' controls take a white label at 4.5:1 or better (the Swing and Catch discs)
    /// and show their mark on a chalk disc at 4.5:1 or better, the Basils through a darker control green (#3D7D35;
    /// on #4E9A43 only an ink label reached 4.5:1, a muddy disc, and the leaf on chalk 3.3:1).
    public static let spoonBall: [TeamStyle] = [
        TeamStyle(name: "Tomatoes", bright: tomato, deep: HexColor(0xC0352F), hasCreamBand: false, markSymbol: "circle.fill"),
        TeamStyle(name: "Basils", bright: basil, deep: HexColor(0x4E9A43), hasCreamBand: true, markSymbol: "leaf.fill",
                  controlFill: HexColor(0x3D7D35)),
    ]
}

/// Shell spacing, radii, elevation and motion. The `Color`s, fonts and animations are added on iOS in `Theme.swift`.
public enum AppTheme {
    /// Corner radii, always used with `style: .continuous`. Game Box corners are tight, like die-cut card: boxes
    /// and paper, not pills. Nested shapes are concentric (inner = outer - padding, min `tiny`).
    public enum Radius {
        /// 3 pt: swatches, score cells, badges inside pills.
        public static let tiny: CGFloat = 3
        /// 5 pt: pills, icon tiles, chips, small buttons.
        public static let small: CGFloat = 5
        /// 7 pt: lobby rows, avatar tiles, HUD panels, big buttons.
        public static let tile: CGFloat = 7
        /// 9 pt: box lids, game cards, panels, result cards.
        public static let card: CGFloat = 9
        /// 14 pt: sheets, goal / result pop-up cards.
        public static let sheet: CGFloat = 14
    }

    /// The spacing scale: every gap and inset comes from these. The side gutter is `gutter` (16).
    public enum Spacing {
        /// 4 pt.
        public static let xxs: CGFloat = 4
        /// 8 pt. Also the minimum gap between glass and a screen / safe-area edge.
        public static let xs: CGFloat = 8
        /// 12 pt: content inside a card.
        public static let s: CGFloat = 12
        /// 16 pt.
        public static let m: CGFloat = 16
        /// 20 pt.
        public static let l: CGFloat = 20
        /// 24 pt.
        public static let xl: CGFloat = 24
        /// 32 pt: between Home sections.
        public static let xxl: CGFloat = 32
        /// 48 pt.
        public static let xxxl: CGFloat = 48
        /// The side gutter between screen edge and content (16 pt).
        public static let gutter: CGFloat = 16
    }

    /// Stroke widths.
    public enum Stroke {
        /// Separators inside a card (`Line.hairline`).
        public static let hairline: CGFloat = 1
        /// The printed ink outline of cards, lids and big buttons (`Line.ink`).
        public static let ink: CGFloat = 2
        /// The printed outline of small things: chips, pills, small buttons, icon tiles.
        public static let inkFine: CGFloat = 1.5
        /// Selected / "you" / your-turn outline in the player's deep colour, offset by `selectedOffset`.
        public static let selected: CGFloat = 2
        /// Gap between a selected item and its outline.
        public static let selectedOffset: CGFloat = 2
        /// Canvas piece outlines.
        public static let canvasOutline: CGFloat = 1.5
        /// Dashed paths and chalk lines (round caps and joins).
        public static let chalk: CGFloat = 2.5
    }

    /// One drop-shadow layer, always in `DesignTokens.shadowWarm`.
    public struct ShadowLayer: Hashable, Sendable {
        /// Opacity of `shadowWarm`.
        public let opacity: Double
        /// Blur radius in points.
        public let radius: CGFloat
        /// Downward offset in points.
        public let y: CGFloat
    }

    /// Depth. Cards, lids and buttons cast a hard printed shadow (no blur, in `Line.ink`, offset down and right by
    /// `printOffset`), in both modes, like stacked cardboard. 2D pieces on a table keep a soft contact shadow
    /// (`layers`, light mode only). Apply on iOS with `.elevation(_:)`.
    public enum Elevation: Hashable, Sendable, CaseIterable {
        /// Cards and buttons resting on `Surface.base`.
        case resting
        /// A dragged card, a card in hand, a pop-up card, a box lid lifted by a press.
        case lifted
        /// 2D pieces sitting on a table (soft, blurred).
        case contact

        /// The hard printed shadow's offset (x right, y down), or nil for the soft contact shadow.
        public var printOffset: CGSize? {
            switch self {
            case .resting: return CGSize(width: 3, height: 4)
            case .lifted: return CGSize(width: 5, height: 7)
            case .contact: return nil
            }
        }

        /// The shadow layers, drawn in order.
        public var layers: [ShadowLayer] {
            switch self {
            case .resting: return [ShadowLayer(opacity: 0.10, radius: 1, y: 1), ShadowLayer(opacity: 0.08, radius: 14, y: 6)]
            case .lifted: return [ShadowLayer(opacity: 0.16, radius: 20, y: 12)]
            case .contact: return [ShadowLayer(opacity: 0.18, radius: 3, y: 2)]
            }
        }
    }

    /// Motion numbers. On iOS the matching `Animation`s are `AppTheme.Motion.press`, `.state`, `.setDown`, `.hop`,
    /// `.screen`, and `.land` is a 3D squash (see `landSquash`).
    public enum Motion {
        /// Scale of a pressed button or tile.
        public static let pressScale: CGFloat = 0.96
        /// `press` duration (snappy).
        public static let pressDuration: Double = 0.2
        /// `state` duration (snappy).
        public static let stateDuration: Double = 0.28
        /// `setDown` spring response / damping fraction.
        public static let setDownSpring: (response: Double, damping: Double) = (0.42, 0.74)
        /// `hop` spring response / damping fraction.
        public static let hopSpring: (response: Double, damping: Double) = (0.28, 0.62)
        /// `screen` duration (smooth).
        public static let screenDuration: Double = 0.45
        /// `land`: how long the squash holds before springing back with `setDown`.
        public static let landDuration: Double = 0.08
        /// `land`: the squash scale (x, y, z).
        public static let landSquash: SIMD3<Float> = [1.06, 0.88, 1.06]
        /// Entrance rise in points (with a fade).
        public static let entranceRise: CGFloat = 12
        /// Entrance stagger between items, at most `entranceStaggerCap` items.
        public static let entranceStagger: Double = 0.04
        /// How many items get a staggered entrance.
        public static let entranceStaggerCap = 6
        /// Under Reduce Motion, moves and scales become cross-fades no longer than this.
        public static let reducedDuration: Double = 0.2
        /// Results: gap between standings rows landing (last place first).
        public static let standingsGap: Double = 0.15
        /// Toasts auto-dismiss after this long.
        public static let toastDuration: Double = 1.6
        /// Minimum gap between two haptics.
        public static let hapticGap: Double = 0.08
        /// Most the Racing speed FOV kick may add, in degrees.
        public static let maxFOVKick: Float = 6
    }

    /// Tabletop 3D camera limits (Spoon Ball, Kickabout, any 3D board).
    public enum TabletopCamera {
        /// Vertical field of view, degrees.
        public static let fieldOfView: ClosedRange<Float> = 38...45
        /// Camera elevation above the table, degrees.
        public static let elevation: ClosedRange<Float> = 35...55
        /// Never lower than this.
        public static let minimumElevation: Float = 25
        /// Chase cameras (Racing) never go below this.
        public static let minimumChaseElevation: Float = 18
    }

    /// Landscape HUD rules.
    public enum HUD {
        /// Most HUD groups on screen at once.
        public static let maxGroups = 5
        /// Control circle diameter range.
        public static let controlSize: ClosedRange<CGFloat> = 72...78
        /// The main action's circle diameter.
        public static let mainActionSize: CGFloat = 108
        /// Visual diameter of a quiet chrome circle (Leave, game menu, How to play) in games, lobby and results.
        public static let chromeButtonSize: CGFloat = 32
        /// Smallest tappable square for any control; chrome circles sit centred in one.
        public static let hitTarget: CGFloat = 44
    }
}
