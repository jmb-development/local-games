#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// MARK: - Warm Kitchen minefield
//
// The field is a wooden tray of loose glazed kitchen tiles bedded in grout. A hidden square is a raised cream
// tile with a visible lip and a soft contact shadow; digging lifts the tile off and sets the number down on the
// clay bed underneath. A mine leaves a tomato-red bed and a sharp red ring; the treasure a butter-glazed bed and
// a butter glint. Pointers are rings and shape marks in the pointing player's colour, pencil flags their flag.
// The tray is a world object: its colours come from `KitchenPalette` and stay the same in dark mode (the shell
// around it goes dark), and it is drawn once per size.

enum MinefieldLook {
    /// The tray's wood.
    static let wood = KitchenPalette.woodLight
    static let woodShade = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.55)
    static let grain = KitchenPalette.woodDark
    /// The grout the tiles are bedded in (shows in the gaps).
    static let grout = KitchenPalette.grout.mixed(with: KitchenPalette.contact, amount: 0.12)
    /// The clay bed under a lifted tile (light, so the numbers on it read).
    static let bed = KitchenPalette.stoneware.mixed(with: KitchenPalette.chalk, amount: 0.4)
    static let bedShade = KitchenPalette.stoneware.mixed(with: KitchenPalette.contact, amount: 0.2)
    /// A hidden tile's glaze and its fired body (the lip).
    static let tile = KitchenPalette.ceramic
    static let tileEdge = KitchenPalette.stoneware.mixed(with: KitchenPalette.contact, amount: 0.3)
    /// A mine dug up.
    static let mine = KitchenPalette.tomato
    /// The treasure.
    static let treasure = KitchenPalette.butter
    static let treasureInk = KitchenPalette.chocolate
    /// Fixed dark ink for anything printed on the tray (it does not follow dark mode).
    static let ink = AppTheme.Ink.onFill

    /// The colour of a dug square's number: the classic distinct colours (blue, green, red, purple, orange,
    /// then chocolate), from the palette's deep shades darkened a fifth toward `contact`, so each reads on the
    /// clay bed at 4.8:1 or better.
    static func numberColor(_ count: Int) -> Color {
        let index: Int
        switch count {
        case 1: index = 1
        case 2: index = 2
        case 3: index = 0
        case 4: index = 4
        case 5: index = 5
        default: return KitchenPalette.chocolate.color
        }
        let deep = PlayerTint(index: index, shade: .deep)
        return HexColor(red: deep.red, green: deep.green, blue: deep.blue)
            .mixed(with: KitchenPalette.contact, amount: 0.2).color
    }

    /// The corner radius of a tile of `side` points: `Radius.tiny` or a little less on a very small tile.
    static func corner(side: CGFloat) -> CGFloat { min(AppTheme.Radius.tiny, max(3, side * 0.16)) }
}

// MARK: - Tray

/// The wooden tray the tiles sit in: a grained wooden frame with a soft inner edge and a grout bed.
/// `rim` is the frame's width.
struct MinefieldTray: View {
    var rim: CGFloat = 8

    var body: some View {
        let outer = RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous)
        let inner = RoundedRectangle(cornerRadius: max(AppTheme.Radius.tiny, AppTheme.Radius.tile - rim), style: .continuous)
        ZStack {
            MinefieldWood()
                .clipShape(outer)
            inner
                .fill(MinefieldLook.grout.color)
                // The tray's inner wall casts a little shade on the grout along the top.
                .overlay {
                    inner.fill(LinearGradient(stops: [.init(color: AppTheme.Shadow.warm.opacity(0.28), location: 0),
                                                      .init(color: AppTheme.Shadow.warm.opacity(0), location: 0.06)],
                                              startPoint: .top, endPoint: .bottom))
                }
                .overlay { inner.strokeBorder(MinefieldLook.grain.color.opacity(0.45), lineWidth: 1) }
                .padding(rim)
        }
        .compositingGroup()
        .shadow(color: AppTheme.Shadow.warm.opacity(0.3), radius: 6, y: 4)
        .accessibilityHidden(true)
    }
}

/// End-grain light along the frame and a few long grain lines.
private struct MinefieldWood: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [MinefieldLook.wood.mixed(with: KitchenPalette.woodRaw, amount: 0.25).color,
                                  MinefieldLook.wood.color, MinefieldLook.woodShade.color]),
                startPoint: .zero, endPoint: CGPoint(x: size.width * 0.3, y: size.height)))
            var y: CGFloat = 2
            var k = 0
            while y < size.height {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                var x: CGFloat = 0
                while x <= size.width + 12 {
                    let wave = sin(Double(x) / 58 + Double(k) * 1.3) * 1.2
                    line.addLine(to: CGPoint(x: x, y: y + CGFloat(wave)))
                    x += 12
                }
                ctx.stroke(line, with: .color(MinefieldLook.grain.color.opacity(k % 3 == 0 ? 0.16 : 0.08)),
                           lineWidth: k % 3 == 0 ? 1 : 0.6)
                y += 5 + CGFloat((k * 7) % 5)
                k += 1
            }
        }
    }
}

// MARK: - Turn line

/// Whose move it is, on solid crockery: cream with ink, or painted in my deep colour when it is up to me (with a
/// bounce of its symbol). No haptic: the rules already send one when a role starts.
struct MinefieldTurnLine: View {
    let text: String
    let isMine: Bool
    let tint: Color
    let systemImage: String

    @Environment(\.self) private var environment

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: systemImage)
                .symbolEffect(.bounce, value: isMine)
                .contentTransition(.symbolEffect(.replace))
            SwapText(text)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(isMine ? Color.readableLabel(on: tint, in: environment) : AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(minHeight: 44)
        .hudSolid(in: Capsule(), tint: isMine ? tint : nil)
        .animation(AppTheme.Motion.state, value: isMine)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}
#endif
