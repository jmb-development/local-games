#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// One card: a thick glazed tile on the tea towel (see `MemoryMatchLook.swift`). It turns over with its edge
/// showing, lifting off the cloth and settling back with one small overshoot; a found pair is pressed flat in
/// the finder's colour with a short butter glint; a miss sits a little askew until it turns back.
///
/// Equatable on everything it draws (not `onTap`), and the grid wraps it in `.equatable()`, so a flip redraws
/// the cards that changed, not the whole grid.
struct MemoryCardView: View, Equatable {
    let cell: MemoryMatch.Cell
    let look: MemoryMatchPresentation.CardLook
    let index: Int
    let side: CGFloat
    /// Who found this pair, if anyone.
    let matcher: PlayerInfo?
    /// Show the finder's avatar in the corner (multiplayer only).
    let showsMatcherBadge: Bool
    /// Palette index of the player who turned this card up (face-up cards only), for its outline.
    let flipperIndex: Int?
    let isEnabled: Bool
    /// Tapped, waiting for the host.
    let isPending: Bool
    /// Delay of this card in the deal and in the cleared-board wave.
    let waveDelay: Double
    /// The board is cleared: every card does one small hop, in a wave.
    let celebrate: Bool
    let label: String
    let onTap: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The last picture seen on this card, so it is still drawn while the card turns back face down (the view
    /// stops carrying the symbol the moment the host turns it back).
    @State private var lastSymbol: String?
    @State private var placed = false
    @State private var hop = false
    /// 0 hidden, 1 a butter ring at the tile's edge, 2 spread out and faded.
    @State private var glintPhase = 0

    static func == (a: MemoryCardView, b: MemoryCardView) -> Bool {
        a.cell == b.cell && a.look == b.look && a.index == b.index && a.side == b.side && a.matcher == b.matcher
            && a.showsMatcherBadge == b.showsMatcherBadge && a.flipperIndex == b.flipperIndex
            && a.isEnabled == b.isEnabled && a.isPending == b.isPending && a.waveDelay == b.waveDelay
            && a.celebrate == b.celebrate && a.label == b.label
    }

    private var showsFace: Bool { look != .faceDown }
    private var lip: CGFloat { CGFloat(MemoryMatchPresentation.cardLip(side: Double(side))) }
    private var corner: CGFloat { MemoryLook.corner(side: side) }

    var body: some View {
        Button(action: onTap) { tile }
            .buttonStyle(MemoryCardButtonStyle())
            // The style never dims a disabled card (everyone is reading the pictures), and a disabled card still
            // takes the grid's "not yet" nudge gesture.
            .disabled(!isEnabled)
            .accessibilityLabel(Text(label))
            .onChange(of: cell.symbol, initial: true) { _, symbol in
                if let symbol { lastSymbol = symbol }
            }
            .onChange(of: look) { old, new in
                if new == .matched && old != .matched { playGlint() }
            }
            .task(id: celebrate) { await playHop() }
            .onAppear(perform: deal)
    }

    private var tile: some View {
        MemoryTileFlip(turn: showsFace && !reduceMotion ? 1 : 0, side: side, lip: lip, corner: corner,
                       crossFade: reduceMotion, faceShown: showsFace, press: look == .matched ? 1 : 0) {
            MemoryTileBack()
        } face: {
            face
        }
        // The turn: a set-down spring, so the tile lands with one small overshoot (it dips into the cloth).
        // Reduce Motion: a short cross-fade of the two sides instead.
        .animation(reduceMotion ? AppTheme.Motion.reduced : AppTheme.Motion.setDown, value: showsFace)
        // A found pair is pressed into the cloth, both cards together, once the second has landed.
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: look == .matched)
        .overlay { glintRing }
        .rotationEffect(.degrees(look == .miss && !reduceMotion ? (index.isMultiple(of: 2) ? 2 : -2) : 0))
        .scaleEffect(isPending ? 0.96 : 1)
        .offset(y: hop ? -side * 0.12 : (placed || reduceMotion ? 0 : AppTheme.Motion.entranceRise))
        .opacity(placed ? 1 : 0)
        .animation(AppTheme.Motion.setDown, value: look == .miss)
        .animation(AppTheme.Motion.press, value: isPending)
        .frame(width: side, height: side)
        .contentShape(.rect(cornerRadius: corner))
    }

    // MARK: Face

    private var face: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let matcherIndex = matcher?.colorIndex
        return ZStack {
            shape.fill(MemoryLook.face.color)
            if let symbol = cell.symbol ?? lastSymbol {
                Image(systemName: symbol)
                    .font(.system(size: side * 0.42, weight: .semibold))
                    .foregroundStyle(MemoryLook.pictureColor(symbol))
                    .symbolEffect(.bounce, value: look == .matched)
                    .offset(y: matcherIndex == nil ? 0 : -side * 0.04)
                    .accessibilityHidden(true)
            }
            if let matcherIndex {
                // The finder's colour as a band along the bottom edge, like a glazed rim.
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Rectangle()
                        .fill(Color(paletteIndex: matcherIndex, shade: .deep))
                        .frame(height: max(4, side * 0.08))
                }
                .clipShape(shape)
            }
            MemoryTileSheen(shape: shape)
            shape.strokeBorder(outline, lineWidth: outlineWidth)
        }
        .overlay(alignment: .topTrailing) {
            if let matcherIndex, showsMatcherBadge {
                // Colour is never the only cue: the finder's mark sits on the tile too.
                PlayerMarkBadge(colorIndex: matcherIndex, size: max(10, min(16, side * 0.22)))
                    .padding(max(2, side * 0.05))
                    .accessibilityHidden(true)
            }
        }
    }

    private var outline: Color {
        if look == .faceUp, let flipperIndex { return Color(paletteIndex: flipperIndex, shade: .deep) }
        if look == .miss { return MemoryLook.bodyDeep.color }
        return AppTheme.Shadow.warm.opacity(0.18)
    }

    private var outlineWidth: CGFloat {
        switch look {
        case .faceUp: return flipperIndex == nil ? 1 : max(2, side / 28)
        case .miss: return max(1.5, side / 40)
        default: return 1
        }
    }

    // MARK: Moments

    /// A short butter ring that spreads from a freshly found tile once it has landed.
    @ViewBuilder private var glintRing: some View {
        if look == .matched && glintPhase > 0 {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(AppTheme.Accent.butter, lineWidth: max(2, side / 22))
                .frame(height: side - lip)
                .frame(maxHeight: .infinity, alignment: .top)
                .scaleEffect(glintPhase == 2 ? 1.22 : 1)
                .opacity(glintPhase == 1 ? 0.95 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The pair is found (the tile has landed face up by then): the ring appears at its edge, then spreads and fades.
    private func playGlint() {
        guard !reduceMotion else { return }
        Task { @MainActor in
            withAnimation(.easeOut(duration: 0.08)) { glintPhase = 1 }
            try? await Task.sleep(for: .seconds(0.1))
            withAnimation(.easeOut(duration: 0.5)) { glintPhase = 2 }
            try? await Task.sleep(for: .seconds(0.55))
            glintPhase = 0
        }
    }

    /// The deal: 12 pt rise and fade, staggered from the top-left corner.
    private func deal() {
        guard !placed else { return }
        withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion).delay(waveDelay)) {
            placed = true
        }
    }

    /// The cleared-board wave: each card hops once and is set back down.
    private func playHop() async {
        guard celebrate, !reduceMotion else { return }
        try? await Task.sleep(for: .seconds(waveDelay * 2))
        guard !Task.isCancelled else { return }
        withAnimation(AppTheme.Motion.hop) { hop = true }
        try? await Task.sleep(for: .seconds(0.16))
        withAnimation(AppTheme.Motion.setDown) { hop = false }
    }
}

// MARK: - The turning tile

/// A tile of `side` points that turns over about its vertical axis, drawn in 2D so its thickness can show:
/// `turn` 0 is face down, 1 face up. As it turns, the face narrows to `side * |cos|` while the tile's edge (its
/// fired body) widens to `lip * sin`, on the side that faces the viewer; the tile lifts off the cloth (scale,
/// rise, a wider and softer shadow) and comes back down. A spring with a small overshoot carries `turn` past 1
/// for a moment, which reads as the tile pressing into the cloth as it lands.
/// With `crossFade` (Reduce Motion) the tile never turns: the two sides cross-fade by `faceShown`.
struct MemoryTileFlip<Back: View, Face: View>: View, Animatable {
    var turn: Double
    let side: CGFloat
    let lip: CGFloat
    let corner: CGFloat
    let crossFade: Bool
    let faceShown: Bool
    /// 1 for a found pair, which sits pressed flat (a tighter shadow and a smaller lip); 0 otherwise.
    var press: Double
    let back: Back
    let face: Face

    init(turn: Double, side: CGFloat, lip: CGFloat, corner: CGFloat, crossFade: Bool, faceShown: Bool,
         press: Double, @ViewBuilder back: () -> Back, @ViewBuilder face: () -> Face) {
        self.turn = turn
        self.side = side
        self.lip = lip
        self.corner = corner
        self.crossFade = crossFade
        self.faceShown = faceShown
        self.press = press
        self.back = back()
        self.face = face()
    }

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(turn, press) }
        set {
            turn = newValue.first
            press = newValue.second
        }
    }

    var body: some View {
        let angle = turn * .pi
        let c = CGFloat(cos(angle)), s = CGFloat(sin(angle))
        let lift = max(0, s)              // 0 at rest, 1 edge-on
        let dip = min(0, s)               // below 0 only while the spring overshoots on landing
        let flat = CGFloat(press)
        let rest = lip * (1 - 0.5 * flat)
        let faceHeight = side - lip
        let faceWidth = max(0.5, side * abs(c))
        let edge = lip * 1.6 * lift       // the tile's side, seen while it turns
        // Before half-way the leading edge faces the viewer; after it, the trailing one.
        let edgeLeading = c > 0
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack(alignment: .top) {
            // Contact shadow on the cloth: tight at rest, wider, softer and lighter while the tile is up.
            shape
                .fill(AppTheme.Shadow.warm.opacity(0.3 - 0.1 * press - 0.16 * Double(lift)))
                .frame(width: faceWidth + edge, height: faceHeight)
                .blur(radius: 1.5 + 5 * lift)
                .offset(y: rest + 1 + 7 * lift)
            ZStack(alignment: .top) {
                // The fired body: shows as the lip under the face and as the edge while turning.
                shape
                    .fill(LinearGradient(colors: [MemoryLook.body.color, MemoryLook.bodyDeep.color],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: faceWidth + edge, height: faceHeight + rest)
                Group {
                    if crossFade {
                        ZStack {
                            back.opacity(faceShown ? 0 : 1)
                            face.opacity(faceShown ? 1 : 0)
                        }
                    } else if c < 0 {
                        face
                    } else {
                        back
                    }
                }
                .frame(width: faceWidth, height: faceHeight)
                .clipShape(shape)
                .offset(x: edgeLeading ? edge / 2 : -edge / 2)
            }
            .offset(y: lip * 0.5 * flat)
            .scaleEffect(1 + 0.08 * lift + 0.25 * dip)
            .offset(y: -lip * 2 * lift)
        }
        .frame(width: side, height: side, alignment: .top)
    }
}

/// Press feedback for cards without the dimming a plain button applies when disabled.
private struct MemoryCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? AppTheme.Motion.pressScale : 1)
            .animation(AppTheme.Motion.press, value: configuration.isPressed)
    }
}
#endif
