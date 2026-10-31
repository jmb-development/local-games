import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension Werewolf: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Werewolf>) -> some View {
        WerewolfView(context: context)
    }
    #endif
}

#if os(iOS)
/// Root screen. Keeps the per-device UI state — when this phase arrived (for the local countdown), the player
/// currently selected in a grid, and whether the role card is face up — and switches the table on the phase.
struct WerewolfView: View {
    let context: GameViewContext<Werewolf>
    @State private var phaseStart = Date()
    @State private var selection: PlayerID?
    @State private var cardFaceUp = false
    /// True once the role card has been turned over, so "Got it" stays enabled after hiding it again.
    @State private var hasPeeked = false
    @State private var showingRole = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        GameScaffold {
            WerewolfTopBar(context: context, phaseStart: phaseStart, showingRole: $showingRole)
        } table: {
            Group {
                if needsScroll(view) {
                    // Five or more pick tiles: always scroll, so the grid never squeezes under the action bar.
                    ScrollView {
                        paddedStage(view.phase)
                    }
                    .scrollIndicators(.hidden)
                } else {
                    // Scroll only when the stage really overflows: a scroll view holds back touches ~150 ms, so
                    // the pick tiles would only look pressed on a long press.
                    ViewThatFits(in: .vertical) {
                        paddedStage(view.phase)
                            .frame(maxHeight: .infinity, alignment: .top)
                        ScrollView {
                            paddedStage(view.phase)
                        }
                        .scrollIndicators(.hidden)
                    }
                }
            }
            .saturation(me.isDead && view.phase != .gameOver ? 0.55 : 1)
        } hand: {
            WerewolfActionBar(context: context, selection: $selection, hasPeeked: hasPeeked)
        }
        .background { WerewolfBackdrop(phase: view.phase) }
        .environment(\.colorScheme, view.phase.usesNightTheme ? .dark : colorScheme)
        .animation(.smooth(duration: 0.45), value: view.phase)
        .onChange(of: view.phaseSerial) { _, _ in
            phaseStart = .now
            selection = nil
            cardFaceUp = false
            showingRole = false
        }
        .onChange(of: cardFaceUp) { _, faceUp in
            if faceUp { hasPeeked = true }
        }
        .onChange(of: me.hasActed) { _, acted in
            // Hide the role card again as soon as the player taps "Got it".
            if acted && view.phase == .roleReveal { cardFaceUp = false }
            if acted { selection = nil }
        }
        .sensoryFeedback(.success, trigger: me.hasActed) { old, new in !old && new }
        .sheet(isPresented: $showingRole) { RoleSheet(context: context) }
    }

    /// The night and vote grids show one tile per living player; more than four always gets a scrolling stage.
    private func needsScroll(_ view: Werewolf.PublicView) -> Bool {
        (view.phase == .night || view.phase == .voting) && view.living.count > 4
    }

    private func paddedStage(_ phase: Werewolf.Phase) -> some View {
        stage(phase)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func stage(_ phase: Werewolf.Phase) -> some View {
        switch phase {
        case .roleReveal:
            RoleRevealStage(context: context, faceUp: $cardFaceUp)
                .transition(.opacity)
        case .night:
            NightStage(context: context, selection: $selection)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
        case .dawn:
            DawnStage(context: context)
                .transition(.opacity)
        case .discussion:
            DiscussionStage(context: context, phaseStart: phaseStart)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        case .voting:
            VotingStage(context: context, selection: $selection)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        case .verdict:
            VerdictStage(context: context)
                .transition(.opacity.combined(with: .scale(scale: 1.05)))
        case .gameOver:
            GameOverStage(context: context)
                .transition(.opacity)
        }
    }
}
#endif
