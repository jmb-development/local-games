#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// "Next up": the micro-game's symbol, name and how to play, on a big card in its colour. It pops in with a
/// spring and the symbol wiggles while players read.
struct ReflexIntroCard: View {
    let game: Reflex.MicroGame
    let round: Int
    let totalRounds: Int
    @State private var appeared = false
    @State private var wiggle = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tint = Color(paletteIndex: game.paletteIndex)
        let ink = Color.readableText(onPaletteIndex: game.paletteIndex)
        let roundText: String = round >= totalRounds ? "FINAL ROUND" : "ROUND \(round)"
        VStack(spacing: 16) {
            Text(roundText)
                .font(.headline.weight(.heavy))
                .tracking(3)
                .foregroundStyle(ink.opacity(0.85))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .glassEffect(.regular.tint(tint.opacity(0.4)), in: .capsule)
            Image(systemName: game.symbol)
                .font(.system(size: 88, weight: .bold))
                .foregroundStyle(ink)
                .scaleEffect(appeared ? 1 : 0.3)
                .rotationEffect(.degrees(wiggle ? 8 : -8))
                .accessibilityHidden(true)
            Text(game.title)
                .font(.system(size: 42, weight: .black))
                .foregroundStyle(ink)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(game.howTo)
                .font(.title3.weight(.semibold))
                .foregroundStyle(ink.opacity(0.92))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Label("Get ready…", systemImage: "hand.raised.fingers.spread.fill")
                .font(.headline)
                .foregroundStyle(ink.opacity(0.8))
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .padding(.top, 4)
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 36, style: .continuous)
                .fill(tint.gradient)
                .shadow(color: tint.opacity(0.45), radius: 24, y: 10)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 36, style: .continuous)
                .strokeBorder(.white.opacity(0.35), lineWidth: 2)
        }
        .scaleEffect(appeared ? 1 : 0.9)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.55)) { appeared = true }
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { wiggle = true }
        }
    }
}
#endif
