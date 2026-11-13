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
/// Root screen, in the portrait template: the kitchen wall on top (players, the window and lamp, the clock, the
/// status line), the wooden table in the middle with the phase's stage on it, and a cream shelf at the bottom with
/// the one thing to do now. At night the shell switches to its dark, lamp-lit colours and the table dims round the
/// lamp; by day it follows the phone's own setting.
///
/// Keeps the per-device UI state: when this phase arrived (for the local countdown), the player currently selected,
/// and whether the role card is face up.
struct WerewolfView: View {
    let context: GameViewContext<Werewolf>
    @State private var phaseStart = Date()
    @State private var selection: PlayerID?
    @State private var cardFaceUp = false
    /// True once the role card has been turned over, so "Got it" stays enabled after hiding it again.
    @State private var hasPeeked = false
    @State private var showingRole = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        GameScaffold {
            WerewolfTopBar(context: context, phaseStart: phaseStart, showingRole: $showingRole)
        } table: {
            GeometryReader { geo in
                Group {
                    if view.phase == .roleReveal {
                        // The card is sized to the table, so it never needs scrolling (a scroll view would fight
                        // the press-and-hold).
                        paddedStage(view.phase, cardHeight: Self.cardHeight(forTable: geo.size.height))
                            .frame(maxHeight: .infinity, alignment: .center)
                    } else if needsScroll(view) {
                        // Five or more place cards: always scroll, so the grid never squeezes under the shelf.
                        ScrollView {
                            paddedStage(view.phase)
                        }
                        .scrollIndicators(.hidden)
                    } else {
                        // Scroll only when the stage really overflows: a scroll view holds back touches ~150 ms, so
                        // the place cards would only look pressed on a long press.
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
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .saturation(me.isDead && view.phase != .gameOver ? 0.6 : 1)
            .background {
                WerewolfTableTop(mood: view.phase.mood)
                    .ignoresSafeArea(edges: .bottom)
            }
        } hand: {
            WerewolfActionBar(context: context, selection: $selection, hasPeeked: hasPeeked)
        }
        .background { WerewolfRoom(mood: view.phase.mood) }
        .environment(\.colorScheme, view.phase.usesNightTheme ? .dark : colorScheme)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: view.phase)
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
            // Turn the role card back over as soon as the player taps "Got it".
            if acted && view.phase == .roleReveal { cardFaceUp = false }
            if acted { selection = nil }
        }
        // Something set down: one medium tap when my choice, vote or "Got it" lands. The same for every role.
        .sensoryFeedback(.impact(weight: .medium), trigger: me.hasActed) { old, new in !old && new }
        .sheet(isPresented: $showingRole) { RoleSheet(context: context) }
    }

    /// The role card's height for a table this tall: as big as fits with the stage padding, between 220 and 380.
    static func cardHeight(forTable height: CGFloat) -> CGFloat {
        min(380, max(220, (height - AppTheme.Spacing.s * 2 - AppTheme.Spacing.m).rounded(.down)))
    }

    /// The night and vote grids show one card per living player; more than four always gets a scrolling stage.
    private func needsScroll(_ view: Werewolf.PublicView) -> Bool {
        (view.phase == .night || view.phase == .voting) && view.living.count > 4
    }

    private func paddedStage(_ phase: Werewolf.Phase, cardHeight: CGFloat = 340) -> some View {
        stage(phase, cardHeight: cardHeight)
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .padding(.vertical, AppTheme.Spacing.s)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func stage(_ phase: Werewolf.Phase, cardHeight: CGFloat) -> some View {
        switch phase {
        case .roleReveal:
            RoleRevealStage(context: context, faceUp: $cardFaceUp, cardHeight: cardHeight)
                .transition(.opacity)
        case .night:
            NightStage(context: context, selection: $selection)
                .transition(.opacity)
        case .dawn:
            DawnStage(context: context)
                .transition(.opacity)
        case .discussion:
            DiscussionStage(context: context, phaseStart: phaseStart)
                .transition(.opacity)
        case .voting:
            VotingStage(context: context, selection: $selection)
                .transition(.opacity)
        case .verdict:
            VerdictStage(context: context)
                .transition(.opacity)
        case .gameOver:
            GameOverStage(context: context)
                .transition(.opacity)
        }
    }
}
#endif
