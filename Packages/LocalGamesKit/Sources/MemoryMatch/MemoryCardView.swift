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
        let showsFace = cell.showsFace
        Button(action: onTap) {
            ZStack {
                back
                    .opacity(showsFace ? 0 : 1)
                    .animation(faceSwap, value: showsFace)
                front
                    .rotation3DEffect(.degrees(reduceMotion ? 0 : 180), axis: (x: 0, y: 1, z: 0))
                    .opacity(showsFace ? 1 : 0)
                    .animation(faceSwap, value: showsFace)
            }
            .frame(width: side, height: side)
            .rotation3DEffect(.degrees(!reduceMotion && showsFace ? 180 : 0), axis: (x: 0, y: 1, z: 0),
                              perspective: 0.5)
            .animation(.easeInOut(duration: Self.flipDuration), value: showsFace)
            .scaleEffect(isMatched ? 0.86 : (isPending ? 0.95 : 1))
            .opacity(isMatched ? 0.8 : 1)
            .animation(.spring(response: 0.45, dampingFraction: 0.55).delay(isMatched ? Self.flipDuration : 0),
                       value: isMatched)
            .animation(.snappy, value: isPending)
            .overlay {
                if isMatched {
                    SparkleBurst(tint: matcherColor, size: side)
                }
            }
            .contentShape(.rect(cornerRadius: corner))
        }
        .buttonStyle(MemoryCardButtonStyle())
        .disabled(!isEnabled)
        .accessibilityLabel(Text(label))
    }

    /// The faces swap at the half-way point of the flip, when the card is edge-on (instantly), or cross-fade
    /// when Reduce Motion is on.
    private var faceSwap: Animation {
        reduceMotion ? .easeInOut(duration: 0.25) : .linear(duration: 0.01).delay(Self.flipDuration / 2)
    }

    private var back: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(Color(paletteIndex: backPaletteIndex).gradient)
            .overlay {
                RoundedRectangle(cornerRadius: corner * 0.7, style: .continuous)
                    .strokeBorder(backInk.opacity(0.35),
                                  style: StrokeStyle(lineWidth: max(2, side / 30), dash: [side / 12, side / 18]))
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
            Text(cell.emoji ?? "")
                .font(.system(size: side * 0.58))
                .minimumScaleFactor(0.5)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .bottomTrailing) {
            if isMatched, showsMatcherBadge, let matcher {
                Text(matcher.avatar)
                    .font(.system(size: side * 0.17))
                    .frame(width: side * 0.3, height: side * 0.3)
                    .background(Color(player: matcher), in: .circle)
                    .overlay { Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 1.5) }
                    .offset(x: side * 0.06, y: side * 0.06)
                    .accessibilityHidden(true)
            }
        }
        .shadow(color: Color.black.opacity(0.12), radius: 3, y: 2)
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
                Image(systemName: i.isMultiple(of: 2) ? "sparkle" : "star.fill")
                    .font(.system(size: size * (i.isMultiple(of: 2) ? 0.2 : 0.13), weight: .heavy))
                    .foregroundStyle(i.isMultiple(of: 2) ? Color.yellow : tint)
                    .scaleEffect(phase == 1 ? 1 : (phase == 0 ? 0.2 : 0.6))
                    .offset(y: -size * (phase == 0 ? 0.1 : (phase == 1 ? 0.42 : 0.7)))
                    .rotationEffect(.degrees(Double(i) * 45))
                    .opacity(phase == 1 ? 1 : 0)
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
}
#endif
