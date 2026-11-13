#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Spice Rack: four big jars in a 2 × 2 rack. This phone runs its own rhythm: it plays the sequence (each jar
/// lights up in turn), then waits for my taps; a right sequence starts the next, one jar longer, after
/// `SpiceRack.pause`. Taps are checked here at once (the host checks them too) so a slip shows straight away.
struct SpiceRackView: View {
    let view: SpiceRack.View
    let mine: MiniPrivate?
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    /// Longest sequence I've repeated.
    @State private var level = 0
    /// Jars tapped in the current sequence.
    @State private var entered: [Int] = []
    /// When the current show started (this phone's play clock).
    @State private var showStart: Double = 0
    @State private var out = false
    @State private var synced = false
    /// The jar I tapped last, and when (it flashes).
    @State private var flash: (jar: Int, at: Double)?

    private var length: Int { max(SpiceRack.startLength, level + 1) }
    private var finished: Bool { level >= min(SpiceRack.maxLength, view.sequence.count) }

    var body: some View {
        TimelineView(.animation) { _ in
            let t = clock.elapsed()
            let showing = isShowing(t)
            let lit = showing ? litJar(t) : flashJar(t)
            VStack(spacing: 16) {
                MiniHeadline(headline(showing: showing))
                DoneStrip(ids: view.players, done: doneSet, players: players, me: me, labels: labels)
                HStack(spacing: 6) {
                    ForEach(0..<length, id: \.self) { i in
                        Circle()
                            .fill(i < entered.count ? AppTheme.Accent.sage : AppTheme.Surface.oat)
                            .overlay { Circle().strokeBorder(AppTheme.Line.hairline, lineWidth: 1) }
                            .frame(width: 12, height: 12)
                    }
                }
                .opacity(showing || out || finished ? 0 : 1)
                .accessibilityHidden(true)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                    ForEach(0..<SpiceRack.jars, id: \.self) { jar in
                        SpiceJar(jar: jar, lit: lit == jar, dim: out)
                            .onTapGesture { tap(jar, showing: isShowing(clock.elapsed())) }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(SpiceRack.names[jar]))
                            .accessibilityAddTraits(.isButton)
                    }
                }
                .frame(maxWidth: 400)
                .frame(maxHeight: .infinity)
            }
            .fontDesign(.rounded)
            .padding(16)
        }
        .onAppear(perform: sync)
        .sensoryFeedback(.impact(weight: .medium), trigger: entered.count)
        .sensoryFeedback(.success, trigger: level)
        .sensoryFeedback(.error, trigger: out)
    }

    private func headline(showing: Bool) -> String {
        if out { return level > 0 ? "Wrong jar. You remembered \(level)" : "Wrong jar" }
        if finished { return "Every jar, in order" }
        if showing { return "Watch the jars\u{2026}" }
        return "Your turn: \(entered.count) of \(length)"
    }

    private var doneSet: Set<PlayerID> {
        Set(view.out + view.players.indices.filter { view.levels[$0] >= SpiceRack.maxLength }.map { view.players[$0] })
    }

    private var labels: [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        for (i, id) in view.players.enumerated() where i < view.levels.count && view.levels[i] > 0 {
            out[id] = "\(view.levels[i])"
        }
        return out
    }

    /// A phone that arrives mid-game picks up where the host has it and replays the current sequence.
    private func sync() {
        guard !synced else { return }
        synced = true
        // A fresh game starts its first show at 0 on the play clock; only a phone with progress resumes.
        guard let mine, mine.value ?? 0 > 0 || !mine.picks.isEmpty || view.out.contains(me) else { return }
        level = Int(mine.value ?? 0)
        entered = mine.picks
        out = view.out.contains(me)
        showStart = entered.isEmpty ? clock.elapsed() : -100
    }

    private func isShowing(_ t: Double) -> Bool {
        !out && !finished && entered.isEmpty && t < showStart + SpiceRack.showDuration(length: length)
    }

    private func litJar(_ t: Double) -> Int? {
        let s = t - showStart - SpiceRack.lead
        guard s >= 0 else { return nil }
        let k = Int(s / SpiceRack.perJar)
        guard k < length, k < view.sequence.count, s - Double(k) * SpiceRack.perJar < SpiceRack.litFor else { return nil }
        return view.sequence[k]
    }

    private func flashJar(_ t: Double) -> Int? {
        guard let flash, t - flash.at < 0.22 else { return nil }
        return flash.jar
    }

    private func tap(_ jar: Int, showing: Bool) {
        guard !showing, !out, !finished, entered.count < view.sequence.count else { return }
        let t = clock.elapsed()
        flash = (jar, t)
        send(.answer(jar, t: t))
        guard view.sequence[entered.count] == jar else {
            out = true
            return
        }
        entered.append(jar)
        if entered.count >= length {
            level = entered.count
            entered = []
            showStart = t + SpiceRack.pause
        }
    }
}

/// One spice jar: a cream ceramic jar with a wooden lid and a label in its colour with its symbol. Lit, the
/// label fills with the colour, the symbol turns chalk and the jar lifts off the shelf (no glow).
struct SpiceJar: View {
    let jar: Int
    let lit: Bool
    let dim: Bool

    var body: some View {
        let index = SpiceRack.colors[jar]
        let tint = Color(paletteIndex: index)
        let deep = Color(buttonPaletteIndex: index)
        let jarShape = RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
        VStack(spacing: 0) {
            // The lid: turned wood with a darker rim.
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(KitchenPalette.woodLight.color)
                .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(KitchenPalette.woodDark.color, lineWidth: 2) }
                .frame(height: 22)
                .padding(.horizontal, 14)
            jarShape
                .fill(KitchenPalette.ceramic.color)
                .glazeFinish(jarShape)
                .overlay {
                    // The label band.
                    RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                        .fill(lit ? deep : tint.opacity(0.28))
                        .overlay {
                            RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                                .strokeBorder(deep, lineWidth: 2)
                        }
                        .overlay {
                            Image(systemName: SpiceRack.symbols[jar])
                                .font(.system(size: 40, weight: .bold))
                                .foregroundStyle(lit ? Color.readableLabel(onButtonPaletteIndex: index) : deep)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 18)
                }
                .overlay { jarShape.strokeBorder(lit ? deep : AppTheme.Line.hairline, lineWidth: lit ? 3 : 1) }
        }
        .aspectRatio(0.85, contentMode: .fit)
        .scaleEffect(lit ? 1.06 : 1)
        .offset(y: lit ? -6 : 0)
        .elevation(lit ? .lifted : .resting)
        .saturation(dim ? 0.3 : 1)
        .animation(.spring(response: 0.18, dampingFraction: 0.6), value: lit)
        .contentShape(.rect)
    }
}
#endif
