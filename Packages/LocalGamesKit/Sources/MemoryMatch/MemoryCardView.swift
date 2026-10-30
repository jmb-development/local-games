#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// One square card. Flips with a 3D rotation when it turns up or back; a found pair shrinks a little, fades
/// slightly, takes the finder's colour and throws a burst of sparkles.
struct MemoryCardView: View {
    let cell: MemoryMatch.Cell
    let side: CGFloat
    /// Who found this pair, if anyone.
    let matcher: PlayerInfo?
    /// Show the finder's avatar in the corner (multiplayer only).
    let showsMatcherBadge: Bool
    /// Outline colour of a face-up card (the player who turned it).
    let flipTint: Color
    /// Palette index of the card backs (the game's accent).
    let backPaletteIndex: Int
    let isEnabled: Bool
    /// Tapped, waiting for the host.
    let isPending: Bool
    let label: String
    let onTap: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let flipDuration = MemoryMatchPresentation.cardFlipDuration

    private var corner: CGFloat { max(8, side * 0.16) }
    private var isMatched: Bool { cell.matchedBy != nil }
    private var matcherColor: Color { matcher.map { Color(player: $0) } ?? flipTint }
    /// Black or white, whichever reads best on the card back.
    private var backInk: Color { Color.readableText(onPaletteIndex: backPaletteIndex) }

    var body: some View {
        Button(action: onTap) { content }
            .buttonStyle(MemoryCardButtonStyle())
            .disabled(!isEnabled)
            .accessibilityLabel(Text(label))
    }

    /// The flipping card, shrunk while waiting for the host or once its pair is found.
    private var content: some View {
        let scale: CGFloat = isMatched ? 0.86 : (isPending ? 0.95 : 1)
        let fade: Double = isMatched ? 0.8 : 1
        return flipper(showsFace: cell.showsFace)
            .scaleEffect(scale)
            .opacity(fade)
            .animation(matchAnimation, value: isMatched)
            .animation(.snappy, value: isPending)
            .overlay {
                if isMatched {
                    SparkleBurst(tint: matcherColor, size: side)
                }
            }
            .contentShape(.rect(cornerRadius: corner))
    }

    /// Back and front stacked; the stack turns half a revolution (the front is pre-turned, so it reads the
    /// right way round when it comes into view).
    private func flipper(showsFace: Bool) -> some View {
        let turned: Double = !reduceMotion && showsFace ? 180 : 0
        let preTurned: Double = reduceMotion ? 0 : 180
        return ZStack {
            back
                .opacity(showsFace ? 0 : 1)
                .animation(faceSwap, value: showsFace)
            front
                .rotation3DEffect(.degrees(preTurned), axis: (x: 0, y: 1, z: 0))
                .opacity(showsFace ? 1 : 0)
                .animation(faceSwap, value: showsFace)
        }
        .frame(width: side, height: side)
        .rotation3DEffect(.degrees(turned), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        .animation(.easeInOut(duration: Self.flipDuration), value: showsFace)
    }

    /// A found pair settles (shrinks and fades a little) once the flip has finished.
    private var matchAnimation: Animation {
        .spring(response: 0.45, dampingFraction: 0.55).delay(isMatched ? Self.flipDuration : 0)
    }

    /// The faces swap at the half-way point of the flip, when the card is edge-on (instantly), or cross-fade
    /// when Reduce Motion is on.
    private var faceSwap: Animation {
        reduceMotion ? .easeInOut(duration: 0.25) : .linear(duration: 0.01).delay(Self.flipDuration / 2)
    }

    /// Dashes of the inner border; solid on a tiny card (an all-zero dash pattern is invalid in Core Graphics).
    private var backDash: [CGFloat] { side >= 12 ? [side / 12, side / 18] : [] }

    private var back: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(Color(paletteIndex: backPaletteIndex).gradient)
            .overlay {
                RoundedRectangle(cornerRadius: corner * 0.7, style: .continuous)
                    .strokeBorder(backInk.opacity(0.35),
                                  style: StrokeStyle(lineWidth: max(2, side / 30), dash: backDash))
                    .padding(side * 0.08)
            }
            .overlay {
                Image(systemName: "questionmark")
                    .font(.system(size: side * 0.36, weight: .heavy, design: .rounded))
                    .foregroundStyle(backInk.opacity(0.85))
            }
            .shadow(color: Color.black.opacity(0.18), radius: 3, y: 2)
    }

    private var front: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(.background)
            if isMatched {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(matcherColor.opacity(0.3))
            }
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(isMatched ? matcherColor : flipTint, lineWidth: max(2.5, side / 22))
            if let symbol = cell.symbol {
                Image(systemName: symbol)
                    .font(.system(size: side * 0.42, weight: .semibold))
                    .foregroundStyle(Self.faceColor(symbol).gradient)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isMatched, showsMatcherBadge, let matcher {
                PlayerAvatarView(player: matcher, size: side * 0.3)
                    .overlay { Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 1.5) }
                    .offset(x: side * 0.06, y: side * 0.06)
                    .accessibilityHidden(true)
            }
        }
        .shadow(color: Color.black.opacity(0.12), radius: 3, y: 2)
    }

    /// A stable colour per picture (same on every phone), skipping yellow, which is hard to see on white.
    static func faceColor(_ symbol: String) -> Color {
        let palette = [0, 1, 2, 4, 5, 6, 7]
        let hash = symbol.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Color(paletteIndex: palette[hash % palette.count])
    }
}

/// Press feedback for cards without the dimming a plain button applies when disabled.
private struct MemoryCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Little stars that pop out of a freshly found pair, then fade away. Nothing when Reduce Motion is on.
private struct SparkleBurst: View {
    let tint: Color
    let size: CGFloat
    /// 0 hidden, 1 popped out, 2 flown away.
    @State private var phase = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                sparkle(i)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            guard !reduceMotion else { return }
            try? await Task.sleep(for: .seconds(MemoryMatchPresentation.cardFlipDuration))
            withAnimation(.easeOut(duration: 0.22)) { phase = 1 }
            try? await Task.sleep(for: .seconds(0.25))
            withAnimation(.easeIn(duration: 0.6)) { phase = 2 }
        }
    }

    /// Star `i` of 8, spread every 45°: big yellow sparkles alternate with small stars in the finder's colour.
    private func sparkle(_ i: Int) -> some View {
        let big = i.isMultiple(of: 2)
        let glyph: CGFloat = big ? 0.2 : 0.13
        let color: Color = big ? .yellow : tint
        let scale: CGFloat
        let distance: CGFloat
        switch phase {
        case 0: scale = 0.2; distance = 0.1
        case 1: scale = 1; distance = 0.42
        default: scale = 0.6; distance = 0.7
        }
        return Image(systemName: big ? "sparkle" : "star.fill")
            .font(.system(size: size * glyph, weight: .heavy))
            .foregroundStyle(color)
            .scaleEffect(scale)
            .offset(y: -size * distance)
            .rotationEffect(.degrees(Double(i) * 45))
            .opacity(phase == 1 ? 1 : 0)
    }
}
#endif
